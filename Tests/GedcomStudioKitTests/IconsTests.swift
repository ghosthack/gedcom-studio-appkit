import AppKit
import Testing
@testable import GedcomStudioKit

/// Port of `IconsTest`.
@MainActor
struct IconsTests {
    @Test func testEveryIconParsesAndPaints() throws {
        var n = 0
        for name in Icons.catalog.keys.sorted() {
            let img = Icons.image(name, 16)
            XCTAssertTrue(painted(img), name + " paints nothing")
            n += 1
        }
        XCTAssertTrue(n > 25, "found \(n) icons")
    }

    @Test func testPathDataWithCurvesAndArcs() throws {
        let p = try Icons.parse("M2 2C2 8 8 8 8 2S14 -4 14 2Q17 5 20 2T22 2A2 2 0 1 1 18 2z")
        let b = p.boundingBoxOfPath
        XCTAssertTrue(abs(b.minX - 2) < 0.01, "\(b.minX)")
        XCTAssertTrue(b.maxX >= 21.9, "\(b.maxX)")
        XCTAssertThrowsError(try Icons.parse("1 2"))
    }

    @Test func testAppIconRendersAtEverySize() {
        for s in AppIcon.sizes {
            let img = AppIcon.render(s)
            XCTAssertEqual(s, img.width)
            let rep = NSBitmapImageRep(cgImage: img)
            // the centre is opaque: the green square
            XCTAssertEqual(1.0, rep.colorAt(x: s / 2, y: s / 2)?.alphaComponent ?? 0, "size \(s)")
            // a corner is transparent
            XCTAssertEqual(0.0, rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, "size \(s)")
        }
    }

    @Test func testAvatarColoursMatchJava() {
        // String.hashCode: "I1Maria Rossi" and "?" as Java computes them
        XCTAssertEqual(Int32(63), Ui.javaHash("?"))
        XCTAssertEqual(Int32(-1_117_832_518), Ui.javaHash("I1Maria Rossi"))
        XCTAssertEqual(Int(Int32(-1_117_832_518) % 8 + 8) % 8, Ui.avatarIndex("I1Maria Rossi"))
    }

    private func painted(_ img: NSImage) -> Bool {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
        NSGraphicsContext.restoreGraphicsState()
        for y in 0..<32 { for x in 0..<32 where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 { return true } }
        return false
    }
}
