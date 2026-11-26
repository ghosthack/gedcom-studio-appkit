import AppKit
import ImageIO

/// Pictures from the daemon, loaded in the background and cached: originals,
/// and the cropped, scaled copies the UI paints (made at twice the size, so
/// they stay sharp on Retina screens).
///
/// Asking for a picture that isn't loaded yet returns nil and starts loading
/// it; the view that asked is redrawn when it arrives.
///
/// Crops: a person summary carries its photo's crop as `photoCrop`. Daemons
/// from before that field send only the address; for those, crops learnt from
/// loaded people are remembered by address, and for a summary photo whose crop
/// is not known yet the person is fetched once to learn it.
public final class Images: @unchecked Sendable {

    static let scale = 2
    private static let personPhoto = try! NSRegularExpression(pattern: "/api/v1/files/([^/]+)/people/([^/]+)/photos/\\d+")

    private let api: Api
    private let slots = DispatchSemaphore(value: 4)
    private let lock = NSLock()
    private var originals = Lru<CGImage>(40)
    private var scaled = Lru<CGImage>(400)
    private var loading = Set<String>()
    private var failedUrls = Set<String>()
    private var crops: [String: Model.Crop?] = [:]
    private var cropLookups = Set<String>()
    private var waiting: [String: [WeakView]] = [:]

    public init(_ api: Api) { self.api = api }

    private struct WeakView { weak var view: NSView? }

    /// A small least-recently-used map.
    private struct Lru<V> {
        let max: Int
        var map: [String: V] = [:]
        var order: [String] = []
        init(_ max: Int) { self.max = max }
        mutating func get(_ k: String) -> V? {
            guard let v = map[k] else { return nil }
            if let i = order.firstIndex(of: k) { order.remove(at: i); order.append(k) }
            return v
        }
        mutating func put(_ k: String, _ v: V) {
            if map.updateValue(v, forKey: k) == nil { order.append(k) }
            while order.count > max { map.removeValue(forKey: order.removeFirst()) }
        }
        mutating func clear() { map.removeAll(); order.removeAll() }
    }

    /// Remembers the crops of a person's photos.
    public func learn(_ p: Model.Person) {
        lock.lock()
        for ph in p.photos { if let u = ph.url { crops[u] = .some(ph.crop) } }
        lock.unlock()
    }

    /// Forgets everything (the file changed on disk, or the daemon restarted:
    /// addresses may now name other pictures).
    public func clear() {
        lock.lock()
        originals.clear()
        scaled.clear()
        failedUrls.removeAll()
        crops.removeAll()
        cropLookups.removeAll()
        lock.unlock()
    }

    public func failed(_ url: String) -> Bool { lock.lock(); defer { lock.unlock() }; return failedUrls.contains(url) }

    /// The whole picture, or nil while it loads (or if it can't be read).
    public func original(_ url: String?, _ repaint: NSView?) -> CGImage? {
        guard let url else { return nil }
        lock.lock()
        if let img = originals.get(url) { lock.unlock(); return img }
        if failedUrls.contains(url) { lock.unlock(); return nil }
        addWaiting(url, repaint)
        let start = loading.insert(url).inserted
        lock.unlock()
        if start { Bg.execute { self.load(url) } }
        return nil
    }

    /// The picture cropped as GEDCOM says (when `useKnownCrop`, `knownCrop`;
    /// otherwise the crop learnt for its address) and scaled to cover a
    /// `width`×`height` frame, at `scale` times that size. Nil while anything it
    /// needs is still loading.
    public func cover(_ url: String?, _ knownCrop: Model.Crop?, _ useKnownCrop: Bool, _ width: Int, _ height: Int,
                      _ repaint: NSView?) -> CGImage? {
        guard let url else { return nil }
        let crop: Model.Crop?
        if useKnownCrop {
            crop = knownCrop
        } else {
            lock.lock()
            let c = crops[url]
            lock.unlock()
            guard let c else {
                lookUpCrop(url, repaint)
                return nil
            }
            crop = c
        }
        let key = url + "|\(width)x\(height)|" + (crop.map { $0.description } ?? "null")
        lock.lock()
        if let img = scaled.get(key) { lock.unlock(); return img }
        lock.unlock()
        guard let original = original(url, repaint) else { return nil }
        let region = PhotoMath.cover(PhotoMath.cropRect(original.width, original.height, crop), width, height)
        guard let img = Images.scale(original, region, width * Images.scale, height * Images.scale) else { return nil }
        lock.lock()
        scaled.put(key, img)
        lock.unlock()
        return img
    }

    /// The crop for a summary's photo address is not known: fetch the person.
    private func lookUpCrop(_ url: String, _ repaint: NSView?) {
        lock.lock()
        addWaiting(url, repaint)
        let first = cropLookups.insert(url).inserted
        lock.unlock()
        guard first else { return }
        let ns = url as NSString
        guard let m = Images.personPhoto.firstMatch(in: url, range: NSRange(location: 0, length: ns.length)) else {
            lock.lock()
            crops[url] = .some(nil)
            lock.unlock()
            notifyWaiting(url)
            return
        }
        let fileId = ns.substring(with: m.range(at: 1)).removingPercentEncoding ?? ""
        let key = ns.substring(with: m.range(at: 2)).removingPercentEncoding ?? ""
        Bg.execute {
            self.slots.wait()
            if let p = try? self.api.person(fileId, key) { self.learn(p) }
            self.slots.signal()
            self.lock.lock()
            if self.crops[url] == nil { self.crops[url] = .some(nil) }
            self.lock.unlock()
            self.notifyWaiting(url)
        }
    }

    private func load(_ url: String) {
        slots.wait()
        let img: CGImage? = {
            guard let data = try? api.bytes(url), let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            // honour EXIF orientation as browsers do
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 8192]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        }()
        slots.signal()
        lock.lock()
        if let img { originals.put(url, img) } else { failedUrls.insert(url) }
        loading.remove(url)
        lock.unlock()
        notifyWaiting(url)
    }

    /// Call with the lock held.
    private func addWaiting(_ url: String, _ v: NSView?) {
        guard let v else { return }
        waiting[url, default: []].append(WeakView(view: v))
    }

    private func notifyWaiting(_ url: String) {
        lock.lock()
        let list = waiting.removeValue(forKey: url) ?? []
        lock.unlock()
        let views = list.compactMap { $0.view }
        nonisolated(unsafe) let vs = views
        Bg.later { vs.forEach { $0.needsDisplay = true; ($0 as? ImageWaiter)?.imageArrived() } }
    }

    /// High-quality downscale of `region` of `src` to `w`×`h`.
    static func scale(_ src: CGImage, _ region: IntRect, _ w: Int, _ h: Int) -> CGImage? {
        var r = region.cgRect.intersection(CGRect(x: 0, y: 0, width: src.width, height: src.height))
        if r.isEmpty { r = CGRect(x: 0, y: 0, width: src.width, height: src.height) }
        guard let cropped = src.cropping(to: r) else { return nil }
        let ow = max(1, w), oh = max(1, h)
        guard let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: ow, height: oh))
        return ctx.makeImage()
    }
}

/// A view that wants to know when a picture it asked for arrived (beyond a redraw).
@objc protocol ImageWaiter {
    func imageArrived()
}
