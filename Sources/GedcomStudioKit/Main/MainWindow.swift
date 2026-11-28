import AppKit
import GedcomClient
import GedcomJSON
import UniformTypeIdentifiers

/// The app's window: a toolbar, the sidebar (file, search, people, library),
/// the main area showing one `Place` at a time with back/forward history, and
/// a status bar. It owns every action pages and menus can take, and keeps
/// all daemon calls off the main thread. Port of `MainWindow.java`.
@MainActor
public final class MainWindow: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate, Actions {

    public static let appName = "Gedcom Studio"

    let api: Api
    public let images: Images
    private(set) var sidebar: Sidebar!
    let statusBar = StatusBar()
    let toast = Toast()
    private let pageHolder = PageHolder()
    private let history = History<Place>()
    private var watcher: ChangeWatcher!
    private var split: NSSplitViewController!
    /// Open edit forms by `person:KEY`, `family:KEY` or `record:KEY`.
    private var openEditors: [String: NSWindowController] = [:]

    private var followSystem = Prefs.theme == nil
    private(set) var file: Model.FileInfo?
    private(set) var current: Place = .welcome
    private(set) var currentPerson: Model.Person?
    private var generation = 0
    private var dirtyCount = 0
    /// Bumped each time a page finishes loading (for tests and screenshots).
    private(set) var pagesShown = 0

    // toolbar
    // Native toolbar items, so macOS 26+ draws them in Liquid Glass capsules; related
    // ones share a capsule as NSToolbarItemGroups (as in microhm-appkit).
    private var backItem, forwardItem, homeTItem, editTItem, saveTItem, themeTItem: NSToolbarItem!
    private var relativesItem: NSMenuToolbarItem!
    private var viewSwitch: NSToolbarItemGroup!
    private var toolbarItems: [NSToolbarItem.Identifier: NSToolbarItem] = [:]

    // menu items whose state follows the page
    private var menuState: [() -> Void] = []

    /// How an edit form is shown: as a sheet; tests may replace it.
    var presenter: (NSWindowController & Presentable) -> Void = { $0.present() }

    public init(connection: Connection) {
        api = Api(connection)
        images = Images(api)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = MainWindow.appName
        // No titlebar material: the full-height sidebar runs under the glass toolbar and the
        // pages lay out below it (the safe area), as in microhm-appkit. A material there
        // shows as a jog at the sidebar edge and a separator that starts past the divider.
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 900, height: 560)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildToolbar()
        buildContent()
        NSApp.mainMenu = buildMenu()

        connection.onStatus { [weak self] s in self?.statusBar.connection(s) }
        statusBar.connection(connection.status)
        connection.onStatus { [weak self] s in
            if s.state == .lost {
                self?.toast.show("Lost the connection to the daemon; reconnecting… Nothing here is lost while it is away.", error: true)
            }
        }
        watcher = ChangeWatcher(api, ChangeWatcher.Listener(
            changed: { [weak self] fileId, _ in
                guard let self, self.file?.id == fileId else { return }
                self.changedElsewhere()
            },
            gone: { [weak self] fileId, _ in
                guard let self, let f = self.file, f.id == fileId else { return }
                self.toast.show(f.name + " was closed in the daemon (by another window or the shell).", error: true, action: "Reopen") {
                    [weak self] in self?.openFile(f.path)
                }
            },
            reconnected: { [weak self] in
                guard let self else { return }
                self.images.clear()
                self.toast.show("Reconnected to the daemon.", error: false)
                if let f = self.file { self.openFile(f.path) } else { self.show(self.current, refresh: true) }
            }))

        if let b = Prefs.bounds {
            window.setFrame(NSRectFromString(b), display: false)
        } else {
            window.center()
        }
        if let t = Prefs.theme { Theme.apply(t) }
        // following the system needs no polling: AppKit redraws with the new appearance,
        // and the toolbar's sun/moon is updated when it changes
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateToolbar() }
        }
        updateToolbar()
    }

    private var appearanceObserver: NSKeyValueObservation?

    required init?(coder: NSCoder) { fatalError() }

    // ---- start -----------------------------------------------------------------------

    /// Shows the file given on the command line, else the last one, else the welcome page.
    public func start(_ fileArg: String?) {
        watcher.start()
        if let fileArg {
            openFile(URL(fileURLWithPath: fileArg).standardizedFileURL.path)
            return
        }
        if let last = Prefs.lastFile, FileManager.default.fileExists(atPath: last) {
            openFile(last)
        } else {
            go(.welcome)
        }
    }

    // ---- layout ----------------------------------------------------------------------

    private func buildContent() {
        sidebar = Sidebar(api: api, actions: self) { [weak self] v in self?.showFileMenu(v) }
        let main = NSViewController()
        let stage = NSView()
        pageHolder.translatesAutoresizingMaskIntoConstraints = false
        // below the toolbar: the window's content runs under it (full-size content view)
        stage.addSubview(pageHolder)
        NSLayoutConstraint.activate([
            pageHolder.topAnchor.constraint(equalTo: stage.safeAreaLayoutGuide.topAnchor),
            pageHolder.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            pageHolder.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            pageHolder.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
        ])
        stage.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: stage.bottomAnchor, constant: -22),
            toast.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            toast.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, constant: -48),
        ])
        let wide = toast.widthAnchor.constraint(equalToConstant: 560)
        wide.priority = .defaultHigh
        wide.isActive = true
        main.view = stage

        split = NSSplitViewController()
        // before the first item: the controller's view is this split view from then on
        let splitView = SeamlessSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        split.splitView = splitView
        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        side.minimumThickness = 220
        side.maximumThickness = 520
        side.canCollapse = true
        split.addSplitViewItem(side)
        let content = NSSplitViewItem(viewController: main)
        content.titlebarSeparatorStyle = .none
        content.minimumThickness = 480
        split.addSplitViewItem(content)
        split.splitView.autosaveName = Prefs.enabled ? "GedcomStudioSplit" : nil

        let root = NSViewController()
        let rootView = NSView()
        split.view.translatesAutoresizingMaskIntoConstraints = false
        root.addChild(split)
        rootView.addSubview(split.view)
        rootView.addSubview(statusBar)
        NSLayoutConstraint.activate([
            split.view.topAnchor.constraint(equalTo: rootView.topAnchor),
            split.view.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            split.view.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])
        root.view = rootView
        window!.contentViewController = root
        window!.setContentSize(NSSize(width: 1280, height: 820))
        // the sidebar's width as it was left
        DispatchQueue.main.async { [weak self] in
            guard let self, !Prefs.enabled || self.split.splitView.autosaveName == nil
                    || UserDefaults.standard.object(forKey: "NSSplitView Subview Frames GedcomStudioSplit") == nil else { return }
            self.split.splitView.setPosition(CGFloat(Prefs.sidebarWidth), ofDividerAt: 0)
        }
    }

    // ---- toolbar ---------------------------------------------------------------------

    private static let navItem = NSToolbarItem.Identifier("nav")
    private static let homeItem = NSToolbarItem.Identifier("home")
    private static let viewsItem = NSToolbarItem.Identifier("views")
    private static let pageItem = NSToolbarItem.Identifier("page")
    private static let fileItem = NSToolbarItem.Identifier("file")

    private func toolItem(_ id: String, _ icon: String, _ label: String, _ tip: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier(id))
        item.image = Icons.image(icon, 16)
        item.label = label
        item.paletteLabel = label
        item.toolTip = tip
        item.target = self
        item.action = action
        item.isBordered = true
        item.autovalidates = false // updateToolbar sets isEnabled
        return item
    }

    private func group(_ id: NSToolbarItem.Identifier, _ label: String, _ items: [NSToolbarItem]) -> NSToolbarItemGroup {
        let g = NSToolbarItemGroup(itemIdentifier: id)
        g.label = label
        g.paletteLabel = label
        g.subitems = items
        return g
    }

    private func buildToolbar() {
        backItem = toolItem("back", "back", "Back", "Back (⌘[)", #selector(toolbarBack))
        forwardItem = toolItem("forward", "forward", "Forward", "Forward (⌘])", #selector(toolbarForward))
        homeTItem = toolItem("homePerson", "home", "Home", "Home person (⇧⌘H)", #selector(toolbarHome))
        viewSwitch = NSToolbarItemGroup(itemIdentifier: MainWindow.viewsItem,
                                        images: ["user", "ancestors", "descendants"].map { Icons.image($0, 16) },
                                        selectionMode: .selectOne,
                                        labels: ["Person", "Ancestors", "Descendants"],
                                        target: self, action: #selector(viewSwitched))
        viewSwitch.label = "View"
        viewSwitch.paletteLabel = "View"
        for (sub, tip) in zip(viewSwitch.subitems, ["Person page (⌘1)", "Ancestors chart (⌘2)", "Descendants chart (⌘3)"]) {
            sub.toolTip = tip
        }
        editTItem = toolItem("edit", "edit", "Edit", "Edit (⌘E)", #selector(toolbarEdit))
        relativesItem = NSMenuToolbarItem(itemIdentifier: NSToolbarItem.Identifier("relatives"))
        relativesItem.image = Icons.image("userPlus", 16)
        relativesItem.label = "Relatives"
        relativesItem.paletteLabel = "Relatives"
        relativesItem.toolTip = "Add or link a relative"
        relativesItem.autovalidates = false
        let relativesMenu = NSMenu(title: "Relatives")
        relativesMenu.identifier = NSUserInterfaceItemIdentifier("relatives")
        relativesMenu.autoenablesItems = false
        relativesMenu.delegate = self
        relativesItem.menu = relativesMenu
        saveTItem = toolItem("save", "save", "Save", "Save (⌘S)", #selector(toolbarSave))
        themeTItem = toolItem("theme", "moon", "Theme", "Switch to the dark theme", #selector(toolbarTheme))

        let toolbar = NSToolbar(identifier: "GedcomStudioToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window!.toolbar = toolbar
        window!.toolbarStyle = .unified
    }

    @objc private func toolbarBack() { back() }
    @objc private func toolbarForward() { forward() }
    @objc private func toolbarHome() { goHome() }
    @objc private func toolbarEdit() { editCurrent() }
    @objc private func toolbarSave() { save() }
    @objc private func toolbarTheme() { toggleTheme() }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, MainWindow.navItem, MainWindow.homeItem, .space, MainWindow.viewsItem,
         .flexibleSpace, MainWindow.pageItem, MainWindow.fileItem]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item: NSToolbarItem
        switch id {
        case MainWindow.navItem: item = group(id, "Back/Forward", [backItem, forwardItem])
        case MainWindow.homeItem: item = homeTItem
        case MainWindow.viewsItem: item = viewSwitch
        case MainWindow.pageItem: item = group(id, "Edit", [editTItem, relativesItem])
        case MainWindow.fileItem: item = group(id, "File", [saveTItem, themeTItem])
        default: return nil
        }
        toolbarItems[id] = item
        return item
    }

    @objc private func viewSwitched() { switchView(viewSwitch.selectedIndex) }

    private func toggleTheme() { setTheme(Theme.current().other) }

    /// The user chose a theme: use it, and keep it for next time.
    func setTheme(_ t: Theme) {
        followSystem = false
        Prefs.theme = t
        Theme.apply(t)
        updateToolbar()
    }

    /// Back to following the system's appearance, now and live.
    private func followSystemTheme() {
        followSystem = true
        Prefs.theme = nil
        Theme.apply(nil)
        updateToolbar()
    }

    private func updateToolbar() {
        let hasFile = file != nil
        backItem.isEnabled = history.canGoBack
        forwardItem.isEnabled = history.canGoForward
        homeTItem.isEnabled = hasFile && !(file?.home.isBlank ?? true)
        let person = hasFile && current.personKey != nil
        viewSwitch.isEnabled = person
        viewSwitch.subitems.forEach { $0.isEnabled = person }
        switch current {
        case .personPage: viewSwitch.selectedIndex = 0
        case .ancestors: viewSwitch.selectedIndex = 1
        case .descendants: viewSwitch.selectedIndex = 2
        default: viewSwitch.selectedIndex = -1
        }
        let editable = person || isFamilyPage || isRecordPage
        editTItem.isEnabled = editable
        editTItem.toolTip = isFamilyPage ? "Edit this family (⌘E)" : isRecordPage ? "Edit this record (⌘E)" : "Edit this person (⌘E)"
        relativesItem.isEnabled = person
        saveTItem.isEnabled = hasFile
        saveTItem.toolTip = dirtyCount == 0 ? "Nothing to save (⌘S)"
            : dirtyCount == 1 ? "Save 1 unsaved edit (⌘S)" : "Save \(dirtyCount) unsaved edits (⌘S)"
        saveTItem.image = MainWindow.badged(Icons.image("save", 16), dirtyCount)
        let dark = Theme.current().isDark
        themeTItem.image = Icons.image(dark ? "sun" : "moon", 16)
        themeTItem.toolTip = dark ? "Switch to the light theme" : "Switch to the dark theme"
        window?.subtitle = crumbText()
        menuState.forEach { $0() }
        window?.title = file.map { $0.name + (dirtyCount > 0 ? " — edited" : "") } ?? MainWindow.appName
        window?.isDocumentEdited = dirtyCount > 0
        window?.representedURL = file.map { URL(fileURLWithPath: $0.path) }
    }

    private var isFamilyPage: Bool { if case .familyPage = current { return true }; return false }
    private var isRecordPage: Bool { if case .recordPage = current { return true }; return false }
    private var isPersonPage: Bool { if case .personPage = current { return true }; return false }

    /// The toolbar's location text (the window's subtitle here).
    func crumbText() -> String {
        guard file != nil else { return "" }
        switch current {
        case .personPage(let k):
            if let p = currentPerson, p.key.caseInsensitiveCompare(k) == .orderedSame { return p.summary.displayName }
            return ""
        case .familyPage(let k): return "Family " + k
        case .recordPage(let k): return "Record " + k
        case .recordList(let kind): return Place.Kinds.plural(kind)
        case .warnings: return "Warnings"
        default: return ""
        }
    }

    /// The save icon with the number of unsaved edits on its corner.
    static func badged(_ base: NSImage, _ count: Int) -> NSImage {
        guard count > 0 else { return base }
        let text = count > 99 ? "99+" : String(count)
        let font = NSFont.boldSystemFont(ofSize: 9.5)
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let h: CGFloat = 14
        let w = max(h, str.size().width + 8)
        let size = NSSize(width: base.size.width + w / 2 + 3, height: base.size.height + 5)
        let img = NSImage(size: size, flipped: true) { _ in
            NSGraphicsContext.current?.cgContext.saveGState()
            let tinted = base.copy() as! NSImage
            tinted.isTemplate = false
            NSColor.labelColor.set()
            let r = NSRect(x: 0, y: 5, width: base.size.width, height: base.size.height)
            tinted.draw(in: r)
            r.fill(using: .sourceAtop)
            let bx = base.size.width - w / 2 + 3
            Ui.rgb(0xFF453A).setFill()
            NSBezierPath(roundedRect: NSRect(x: bx, y: 0, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
            let sz = str.size()
            str.draw(at: NSPoint(x: bx + (w - sz.width) / 2, y: (h - sz.height) / 2))
            NSGraphicsContext.current?.cgContext.restoreGState()
            return true
        }
        img.accessibilityDescription = "\(count) unsaved"
        return img
    }

    // ---- menus -----------------------------------------------------------------------

    private func item(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                      _ run: @escaping () -> Void) -> NSMenuItem {
        ClosureMenuItem(title, key: key, modifiers: mods, run)
    }

    private func buildMenu() -> NSMenu {
        let bar = NSMenu()
        let name = MainWindow.appName

        let appMenu = NSMenu(title: name)
        appMenu.addItem(item("About " + name) { [weak self] in self?.about() })
        appMenu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: "Services")
        NSApp.servicesMenu = services.submenu
        appMenu.addItem(services)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide " + name, action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit " + name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        attach(appMenu, to: bar)

        let fileMenu = NSMenu(title: "File")
        fileMenu.autoenablesItems = false
        fileMenu.addItem(item("Open…", "o") { [weak self] in self?.chooseFile() })
        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.delegate = self
        recentMenu.identifier = NSUserInterfaceItemIdentifier("recent")
        recent.submenu = recentMenu
        fileMenu.addItem(recent)
        fileMenu.addItem(.separator())
        let save = item("Save", "s") { [weak self] in self?.save() }
        let saveAs = item("Save As…", "s", [.command, .shift]) { [weak self] in self?.saveAs() }
        let close = item("Close File", "w", [.command, .shift]) { [weak self] in self?.closeFile() }
        fileMenu.addItem(save)
        fileMenu.addItem(saveAs)
        fileMenu.addItem(.separator())
        fileMenu.addItem(close)
        fileMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        menuState.append { [weak self] in
            let has = self?.file != nil
            save.isEnabled = has
            saveAs.isEnabled = has
            close.isEnabled = has
        }
        attach(fileMenu, to: bar)

        let edit = NSMenu(title: "Edit")
        edit.autoenablesItems = true
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        edit.addItem(.separator())
        let editItem = item("Edit Person…", "e") { [weak self] in self?.editCurrent() }
        edit.addItem(editItem)
        let add = NSMenuItem(title: "Add Relative", action: nil, keyEquivalent: "")
        let addMenu = NSMenu(title: "Add Relative")
        for r in RelativeDialogs.relations {
            addMenu.addItem(item(r.label + "…") { [weak self] in
                guard let self, let k = self.current.personKey else { return }
                self.addRelative(k, r.code)
            })
        }
        add.submenu = addMenu
        edit.addItem(add)
        let link = item("Link Existing Person…", "l") { [weak self] in
            guard let self, let k = self.current.personKey else { return }
            self.linkExisting(k)
        }
        edit.addItem(link)
        let unlink = NSMenuItem(title: "Unlink", action: nil, keyEquivalent: "")
        let unlinkMenu = NSMenu(title: "Unlink")
        unlinkMenu.identifier = NSUserInterfaceItemIdentifier("unlink")
        unlinkMenu.delegate = self
        unlink.submenu = unlinkMenu
        edit.addItem(unlink)
        edit.addItem(.separator())
        let newPerson = item("New Person…", "n", [.command, .shift]) { [weak self] in self?.newPerson() }
        edit.addItem(newPerson)
        // custom items are enabled by hand; the text items by the responder chain
        for i in [editItem, add, link, unlink, newPerson] { i.target = i.target ?? self }
        menuState.append { [weak self] in
            guard let self else { return }
            let person = self.file != nil && self.current.personKey != nil
            editItem.title = self.isFamilyPage ? "Edit Family…" : self.isRecordPage ? "Edit Record…" : "Edit Person…"
            editItem.isEnabled = person || self.isFamilyPage || self.isRecordPage
            add.isEnabled = person
            link.isEnabled = person
            unlink.isEnabled = self.isPersonPage && !(self.currentPerson?.relatives().isEmpty ?? true)
            newPerson.isEnabled = self.file != nil
        }
        attach(edit, to: bar)

        let view = NSMenu(title: "View")
        view.autoenablesItems = false
        let v1 = item("Person", "1") { [weak self] in self?.switchView(0) }
        let v2 = item("Ancestors", "2") { [weak self] in self?.switchView(1) }
        let v3 = item("Descendants", "3") { [weak self] in self?.switchView(2) }
        [v1, v2, v3].forEach(view.addItem)
        view.addItem(.separator())
        let lists = [
            item("Families") { [weak self] in self?.go(.recordList("families")) },
            item("Notes") { [weak self] in self?.go(.recordList("notes")) },
            item("Sources") { [weak self] in self?.go(.recordList("sources")) },
            item("Media") { [weak self] in self?.go(.recordList("media")) },
            item("Warnings") { [weak self] in self?.go(.warnings) },
        ]
        lists.forEach(view.addItem)
        view.addItem(.separator())
        let reload = item("Reload", "r") { [weak self] in self?.refreshAll(forceImages: true) }
        view.addItem(reload)
        let appearance = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let appearanceMenu = NSMenu(title: "Appearance")
        let system = item("Follow the System") { [weak self] in self?.followSystemTheme() }
        let light = item("Light") { [weak self] in self?.setTheme(.light) }
        let dark = item("Dark") { [weak self] in self?.setTheme(.dark) }
        [system, light, dark].forEach(appearanceMenu.addItem)
        appearance.submenu = appearanceMenu
        view.addItem(appearance)
        let themeItem = item("Switch Theme", "d", [.command, .shift]) { [weak self] in self?.toggleTheme() }
        view.addItem(themeItem)
        view.addItem(.separator())
        let sidebarItem = NSMenuItem(title: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.command, .control]
        view.addItem(sidebarItem)
        let fullScreen = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        view.addItem(fullScreen)
        menuState.append { [weak self] in
            guard let self else { return }
            let person = self.file != nil && self.current.personKey != nil
            v1.isEnabled = person
            v2.isEnabled = person
            v3.isEnabled = person
            lists.forEach { $0.isEnabled = self.file != nil }
            reload.isEnabled = self.file != nil
            themeItem.title = Theme.current().isDark ? "Switch to Light" : "Switch to Dark"
            system.state = self.followSystem ? .on : .off
            light.state = !self.followSystem && Prefs.theme == .light ? .on : .off
            dark.state = !self.followSystem && Prefs.theme == .dark ? .on : .off
        }
        attach(view, to: bar)

        let goMenu = NSMenu(title: "Go")
        goMenu.autoenablesItems = false
        let back = item("Back", "[") { [weak self] in self?.back() }
        let fwd = item("Forward", "]") { [weak self] in self?.forward() }
        let home = item("Home Person", "h", [.command, .shift]) { [weak self] in self?.goHome() }
        let find = item("Find Person", "f") { [weak self] in self?.sidebar.focusSearch() }
        [back, fwd].forEach(goMenu.addItem)
        goMenu.addItem(.separator())
        [home, find].forEach(goMenu.addItem)
        goMenu.addItem(item("Welcome") { [weak self] in self?.go(.welcome) })
        menuState.append { [weak self] in
            guard let self else { return }
            back.isEnabled = self.history.canGoBack
            fwd.isEnabled = self.history.canGoForward
            home.isEnabled = self.file != nil && !(self.file?.home.isBlank ?? true)
            find.isEnabled = self.file != nil
        }
        attach(goMenu, to: bar)

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        NSApp.windowsMenu = windowMenu
        attach(windowMenu, to: bar)

        let help = NSMenu(title: "Help")
        NSApp.helpMenu = help
        attach(help, to: bar)
        return bar
    }

    private func attach(_ menu: NSMenu, to bar: NSMenu) {
        let i = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        i.submenu = menu
        bar.addItem(i)
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        switch menu.identifier?.rawValue {
        case "recent": fillRecent(menu)
        case "unlink": fillUnlink(menu)
        case "relatives": fillRelatives(menu)
        default: break
        }
    }

    private func fillRecent(_ menu: NSMenu) {
        let api = self.api
        Bg.run({ try api.files() }, { [weak self] files in
            guard let self else { return }
            menu.removeAllItems()
            for f in files.open {
                let i = self.item(f.name + (f.dirtyCount > 0 ? "  •" : "")) { [weak self] in self?.openFile(f.path) }
                i.toolTip = f.path
                menu.addItem(i)
            }
            let closed = files.recent.filter { !$0.open }
            if !files.open.isEmpty && !closed.isEmpty { menu.addItem(.separator()) }
            for r in closed {
                let i = self.item(r.name) { [weak self] in self?.openFile(r.path) }
                i.toolTip = r.path
                i.isEnabled = r.exists
                menu.addItem(i)
            }
            if menu.items.isEmpty {
                let none = NSMenuItem(title: "No recent files", action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
            }
        }, { _ in })
    }

    private func fillUnlink(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let p = currentPerson, isPersonPage else { return }
        for r in p.relatives() {
            menu.addItem(item(r.role + ": " + r.person.displayName + "…") { [weak self] in self?.unlink(p, r) })
        }
    }

    /// The sidebar's file button: the open files, recent ones, and Open….
    private func showFileMenu(_ anchor: NSView) {
        let api = self.api
        Bg.run({ try api.files() }, { [weak self] files in
            guard let self else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            for f in files.open {
                let i = self.item(f.name + (f.dirtyCount > 0 ? "   (\(f.dirtyCount) unsaved)" : "")) { [weak self] in self?.openFile(f.path) }
                i.image = Icons.image("file", 14)
                i.toolTip = f.path
                if f.id == self.file?.id {
                    i.attributedTitle = NSAttributedString(string: i.title, attributes: [.font: NSFont.boldSystemFont(ofSize: 0)])
                }
                menu.addItem(i)
            }
            let closed = files.recent.filter { !$0.open && $0.exists }.prefix(8)
            if !closed.isEmpty {
                menu.addItem(.separator())
                let h = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
                h.isEnabled = false
                menu.addItem(h)
                for r in closed {
                    let i = self.item(r.name) { [weak self] in self?.openFile(r.path) }
                    i.toolTip = r.path
                    menu.addItem(i)
                }
            }
            menu.addItem(.separator())
            menu.addItem(self.item("Open…") { [weak self] in self?.chooseFile() })
            menu.addItem(self.item("Welcome page") { [weak self] in self?.go(.welcome) })
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 4), in: anchor)
        }, { [weak self] e in self?.showError(e) })
    }

    // ---- files ---------------------------------------------------------------------------

    private static var gedTypes: [UTType] {
        [UTType(filenameExtension: "ged"), UTType(filenameExtension: "GED")].compactMap { $0 }
    }

    public func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Open a GEDCOM file"
        panel.message = "Open a GEDCOM file"
        panel.directoryURL = URL(fileURLWithPath: Prefs.lastDirectory)
        panel.allowedContentTypes = MainWindow.gedTypes
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window!) { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            Prefs.lastDirectory = url.deletingLastPathComponent().path
            self?.openFile(url.path)
        }
    }

    public func openFile(_ path: String) {
        let api = self.api
        Bg.run({ try api.open(path) }, { [weak self] info in self?.setFile(info) }, { [weak self] e in
            guard let self else { return }
            if Api.status(e) == 422 || Api.status(e) == 404 {
                self.alert("Can't open the file", "Couldn't open " + path + ":\n" + Api.message(e), style: .warning, buttons: ["OK"]) { _ in }
                if self.file == nil { self.go(.welcome) }
            } else {
                self.showError(e)
            }
        })
    }

    public func forget(_ id: String) {
        let api = self.api
        Bg.run({ try api.forget(id) }, { [weak self] _ in
            guard let self else { return }
            self.show(self.current, refresh: true)
        }, { [weak self] e in self?.showError(e) })
    }

    private func setFile(_ info: Model.FileInfo) {
        let same = file?.id == info.id
        file = info
        dirtyCount = Int(info.dirtyCount)
        Prefs.lastFile = info.path
        statusBar.file(info)
        watcher.watch(info.id, info.revision)
        NSDocumentController.shared.noteNewRecentDocumentURL(URL(fileURLWithPath: info.path))
        if same {
            sidebar.updateInfo(info)
            refreshAll(forceImages: false)
            return
        }
        history.clear()
        currentPerson = nil
        sidebar.setFile(info)
        if !info.home.isBlank { go(.personPage(info.home)) } else { go(.warnings) }
    }

    private func save() {
        guard let f = file else { return }
        doSave(f, force: false, as: nil)
    }

    private func doSave(_ f: Model.FileInfo, force: Bool, as path: String?) {
        let api = self.api
        Bg.run({ try api.save(f.id, force: force, as: path) }, { [weak self] reply in
            guard let self else { return }
            let saved = reply.bool("saved") == true
            self.watcher.saw(Model.num(reply, "revision"))
            self.toast.show(saved ? "Saved " + (Model.str(reply, "path") as NSString).lastPathComponent + "."
                                  : "Nothing to save: " + f.name + " has no unsaved edits.", error: false)
            self.refreshFileInfo()
        }, { [weak self] e in
            guard let self else { return }
            if let a = e as? DaemonClient.ApiException, a.status == 409 {
                if a.body.bool("changedOnDisk") == true {
                    self.alert("The file changed on disk",
                               f.name + " was changed by another program since it was opened.\n\n"
                               + "Saving now replaces those changes with the file as it is here, including your edits.\n"
                               + "To keep the other program's changes instead, close the file without saving and open it again.",
                               style: .warning, buttons: ["Overwrite", "Cancel"], cancel: 1) { [weak self] r in
                        if r == 0 { self?.doSave(f, force: true, as: path) }
                    }
                    return
                }
                if a.body.bool("exists") == true {
                    self.alert("Replace the file?", (path ?? "") + " already exists.\nReplace it?", style: .warning,
                               buttons: ["Replace", "Cancel"], cancel: 1) { [weak self] r in
                        if r == 0 { self?.doSave(f, force: true, as: path) }
                    }
                    return
                }
            }
            self.showError(e)
        })
    }

    private func saveAs() {
        guard let f = file else { return }
        let panel = NSSavePanel()
        panel.title = "Save a copy as"
        panel.directoryURL = URL(fileURLWithPath: f.path).deletingLastPathComponent()
        panel.nameFieldStringValue = (f.path as NSString).lastPathComponent
        panel.allowedContentTypes = MainWindow.gedTypes
        // the daemon asks before replacing a file (409 "exists"), as the Java app does
        panel.beginSheetModal(for: window!) { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            var path = url.path
            if !path.lowercased().hasSuffix(".ged") { path += ".ged" }
            self?.doSave(f, force: true, as: path)
        }
    }

    private func closeFile() {
        guard let f = file else { return }
        let api = self.api
        let dirty = dirtyCount
        if dirty > 0 {
            alert("Close " + f.name,
                  f.name + " has " + MainWindow.plural(dirty, "unsaved edit") + ".\n\nSave them before closing the file, or close it and lose them?",
                  style: .warning, buttons: ["Save and Close", "Close Without Saving", "Cancel"], cancel: 2) { [weak self] r in
                guard let self else { return }
                if r == 0 {
                    Bg.run({
                        _ = try api.save(f.id, force: false, as: nil)
                        try api.close(f.id, force: false)
                    }, { [weak self] _ in self?.afterClose() }, { [weak self] e in self?.showError(e) })
                } else if r == 1 {
                    Bg.run({ try api.close(f.id, force: true) }, { [weak self] _ in self?.afterClose() }, { [weak self] e in self?.showError(e) })
                }
            }
            return
        }
        Bg.run({ try api.close(f.id, force: false) }, { [weak self] _ in self?.afterClose() }, { [weak self] e in self?.showError(e) })
    }

    private func afterClose() {
        file = nil
        dirtyCount = 0
        currentPerson = nil
        history.clear()
        watcher.watch(nil, 0)
        Prefs.lastFile = nil
        sidebar.setFile(nil)
        statusBar.file(nil)
        go(.welcome)
    }

    private func refreshFileInfo() {
        guard let id = file?.id else { return }
        let api = self.api
        Bg.run({ try api.fileInfo(id) }, { [weak self] info in
            guard let self, self.file?.id == info.id else { return }
            self.file = info
            self.dirtyCount = Int(info.dirtyCount)
            // not watcher.saw(info.revision): a newer edit may have landed after the page
            // began loading, and only the watcher reporting it brings the page up to date
            self.sidebar.updateInfo(info)
            self.statusBar.file(info)
            self.updateToolbar()
        }, { _ in })
    }

    // ---- quitting --------------------------------------------------------------------------

    /// Asks before quitting when files have unsaved edits; they stay safe in the
    /// daemon either way, so quitting never loses them.
    func requestQuit(_ quit: @escaping () -> Void, _ cancel: @escaping () -> Void) {
        let api = self.api
        Bg.run({ try api.files() }, { [weak self] files in
            guard let self else { quit(); return }
            let dirty = files.open.filter { $0.dirtyCount > 0 }
            if dirty.isEmpty {
                quit()
                return
            }
            var names = ""
            for f in dirty { names += "   • " + f.name + ": " + MainWindow.plural(Int(f.dirtyCount), "unsaved edit") + "\n" }
            self.alert("Unsaved edits", "Some files have edits that are not saved yet:\n\n" + names
                       + "\nThey stay safe in the gedcom-shell daemon after you quit: open the app (or the shell, or the web app) "
                       + "again and they are still there, ready to save. Save them now?",
                       style: .informational, buttons: ["Save and Quit", "Quit", "Cancel"], cancel: 2) { [weak self] r in
                if r == 1 {
                    quit()
                } else if r == 0 {
                    Bg.run({ for f in dirty { _ = try api.save(f.id, force: false, as: nil) } }, { _ in quit() }, { [weak self] e in
                        self?.showError(e)
                        cancel()
                    })
                } else {
                    cancel()
                }
            }
        }, { _ in quit() })  // no daemon: nothing here to lose
    }

    /// Keeps the window's place and stops following the daemon.
    func saveState() {
        if let w = window { Prefs.bounds = NSStringFromRect(w.frame) }
        if let side = split.splitViewItems.first, !side.isCollapsed {
            Prefs.sidebarWidth = Int(side.viewController.view.frame.width)
        }
        watcher.stop()
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        requestQuit({ NSApp.terminate(nil) }, {})
        return false
    }

    private func about() {
        let api = self.api
        Bg.run({ try api.connection.get("daemon") }, { [weak self] d in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = MainWindow.appName
            alert.informativeText = "Browse and edit GEDCOM family trees.\n\nDaemon " + Model.str(d, "version")
                + " (pid \(Model.num(d, "pid"))) at " + Model.str(d, "bind") + ":\(Model.num(d, "port"))"
                + "\nHome: " + Model.str(d, "home")
            alert.icon = AppIcon.image(64)
            alert.beginSheetModal(for: self.window!)
        }, { [weak self] e in self?.showError(e) })
    }

    // ---- navigation ------------------------------------------------------------------------

    public func go(_ place: Place) {
        if file == nil && place != .welcome { return }
        history.visit(place)
        show(place, refresh: false)
    }

    func back() { if let p = history.back() { show(p, refresh: false) } }
    func forward() { if let p = history.forward() { show(p, refresh: false) } }

    private func goHome() {
        if let f = file, !f.home.isBlank { go(.personPage(f.home)) }
    }

    /// 0 person, 1 ancestors, 2 descendants: the same person, another view.
    private func switchView(_ view: Int) {
        guard let key = current.personKey else {
            updateToolbar()
            return
        }
        switch view {
        case 1:
            if case .ancestors(_, let d) = current { go(.ancestors(key, depth: d)) } else { go(.ancestors(key, depth: 4)) }
        case 2:
            if case .descendants(_, let d) = current { go(.descendants(key, depth: d)) } else { go(.descendants(key, depth: 3)) }
        default:
            go(.personPage(key))
        }
    }

    /// What a page is built from.
    private enum PageData {
        case files(Model.Files), person(Model.Person), pedigree(Model.Pedigree), descendants(Model.Descendants)
        case family(Model.Family), items([RecordViews.Item]), record(Model.RecordDetail), fileInfo(Model.FileInfo)
    }

    /// Loads and shows `place`. With `refresh`, keeps the scroll position (the
    /// same page, updated).
    private func show(_ place: Place, refresh: Bool) {
        generation += 1
        let gen = generation
        current = place
        if let k = place.personKey { sidebar.select(k) }
        sidebar.setPlace(place)
        updateToolbar()
        let f = file
        let api = self.api
        Bg.run({ try MainWindow.load(api, f, place) }, { [weak self] data in
            guard let self, gen == self.generation else { return }
            if case .person(let p) = data { self.currentPerson = p }
            self.setPage(self.build(place, data), keepScroll: refresh)
            self.updateToolbar()
        }, { [weak self] e in
            guard let self, gen == self.generation else { return }
            self.setPage(self.errorPage(place, e), keepScroll: false)
        })
    }

    nonisolated private static func load(_ api: Api, _ f: Model.FileInfo?, _ place: Place) throws -> PageData {
        if place == .welcome { return .files(try api.files()) }
        guard let id = f?.id else { throw DaemonClient.IOError("no file is open") }
        switch place {
        case .personPage(let k): return .person(try api.person(id, k))
        case .ancestors(let k, let d): return .pedigree(try api.pedigree(id, k, depth: d))
        case .descendants(let k, let d): return .descendants(try api.descendants(id, k, depth: d))
        case .familyPage(let k): return .family(try api.family(id, k))
        case .recordList(let kind):
            return .items(kind == "families" ? RecordViews.familyItems(try api.families(id))
                                             : RecordViews.recordItems(try api.records(id, kind: kind, q: nil)))
        case .recordPage(let k): return .record(try api.record(id, k))
        case .warnings: return .fileInfo(try api.fileInfo(id))
        case .welcome: return .files(try api.files())
        }
    }

    private func build(_ place: Place, _ data: PageData) -> NSView {
        switch (place, data) {
        case (.welcome, .files(let files)): return WelcomeView.build(files, self)
        case (.personPage, .person(let p)): return PersonView.build(p, self)
        case (.ancestors(let k, let d), .pedigree(let ped)): return ChartView.ancestors(k, d, ped, self)
        case (.descendants(let k, let d), .descendants(let des)): return ChartView.descendants(k, d, des, self)
        case (.familyPage, .family(let fam)): return FamilyView.build(fam, self)
        case (.recordList(let kind), .items(let items)): return RecordViews.list(kind, items, self)
        case (.recordPage, .record(let r)): return RecordViews.record(r, self)
        case (.warnings, .fileInfo(let info)): return RecordViews.warnings(info, self)
        default: return errorPage(place, DaemonClient.IOError("unexpected reply"))
        }
    }

    private func errorPage(_ place: Place, _ e: Error) -> NSView {
        let s = Ui.stack(10)
        s.add(Ui.title(Api.status(e) == 404 ? "Not found" : "Couldn't show this page"))
        let msg = Ui.paragraph(Api.status(e) == 404
            ? "The daemon has no " + place.title.lowercased() + " in this file. It may have been removed or renamed elsewhere."
            : Api.message(e))
        msg.textColor = Ui.muted
        s.add(msg)
        var links: [NSView] = []
        if history.canGoBack { links.append(Ui.link("Go back") { [weak self] in self?.back() }) }
        links.append(Ui.link("Try again") { [weak self] in self?.show(place, refresh: false) })
        if let f = file, !f.home.isBlank { links.append(Ui.link("Home person") { [weak self] in self?.goHome() }) }
        s.add(Ui.row(14, links), fill: false)
        return Ui.page(s, maxWidth: 720)
    }

    private func setPage(_ page: NSView, keepScroll: Bool) {
        let old = keepScroll ? pageHolder.scrollY : nil
        pageHolder.show(page)
        if let old, let sv = page as? PageScrollView {
            sv.scrollY = old
            DispatchQueue.main.async { sv.scrollY = old }
        }
        pagesShown += 1
    }

    /// Something changed in the file (here or elsewhere): reload what is shown.
    func refreshAll(forceImages: Bool) {
        if forceImages { images.clear() }
        sidebar.refresh()
        refreshFileInfo()
        show(current, refresh: true)
    }

    /// Tells each open form whose record changed (not those whose didn't), and refreshes the page.
    private func changedElsewhere() {
        if let f = file {
            let api = self.api
            for (id, d) in openEditors {
                let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
                let kind = parts[0], key = parts[1]
                Bg.run({ () throws -> Any in
                    switch kind {
                    case "person": return EditDialog.Content.of(try api.person(f.id, key))
                    case "family": return EditDialog.Content.of(try api.family(f.id, key))
                    default: return try api.record(f.id, key)
                    }
                }, { latest in MainWindow.tell(d, latest) }, { _ in MainWindow.tell(d, nil) })  // gone or unreachable: it may have changed
            }
        }
        refreshAll(forceImages: false)
    }

    private static func tell(_ d: NSWindowController, _ latest: Any?) {
        guard d.window?.isVisible ?? false else { return }
        if let e = d as? EditDialog { e.externalChange(latest as? EditDialog.Content) }
        if let r = d as? RecordEditDialog { r.externalChange(latest as? Model.RecordDetail) }
    }

    // ---- editing ---------------------------------------------------------------------------

    private func editCurrent() {
        switch current {
        case .familyPage(let k): editFamily(k)
        case .recordPage(let k): editRecord(k)
        default: if let k = current.personKey { editPerson(k) }
        }
    }

    public func editPerson(_ key: String) {
        guard let f = file, let window else { return }
        let api = self.api
        Bg.run({ (try api.fields(), try api.person(f.id, key)) }, { [weak self] r in
            guard let self else { return }
            let (defs, p) = r
            self.images.learn(p)
            let dialog = EditDialog(owner: window, title: "Edit " + p.summary.displayName,
                                    subtitle: "Changes go to the daemon right away; save the file (⌘S) to write them.",
                                    face: EditDialog.face(self.images, p.summary), kind: "person", replyKey: "person",
                                    defs: defs.person, dates: defs.dates, content: EditDialog.Content.of(p),
                                    save: { body in try api.editPerson(f.id, key, body) },
                                    done: { [weak self] reply in self?.edited(reply, p.summary.displayName) },
                                    openRecord: { [weak self] k in self?.openRecord(k) })
            self.openEditor("person:" + key, dialog)
        }, { [weak self] e in self?.showError(e) })
    }

    public func editFamily(_ key: String) {
        guard let f = file, let window else { return }
        let api = self.api
        Bg.run({ (try api.fields(), try api.family(f.id, key)) }, { [weak self] r in
            guard let self else { return }
            let (defs, fam) = r
            let face = NSImageView(image: Icons.tinted("family", 32, Ui.accent))
            let dialog = EditDialog(owner: window, title: "Edit " + (fam.title.isBlank ? "family " + key : fam.title),
                                    subtitle: "Family " + key + ". Changes go to the daemon right away; save the file (⌘S) to write them.",
                                    face: face, kind: "family", replyKey: "family", defs: defs.family, dates: defs.dates,
                                    content: EditDialog.Content.of(fam),
                                    save: { body in try api.editFamily(f.id, key, body) },
                                    done: { [weak self] reply in self?.edited(reply, "the family") },
                                    openRecord: { [weak self] k in self?.openRecord(k) })
            self.openEditor("family:" + key, dialog)
        }, { [weak self] e in self?.showError(e) })
    }

    public func editRecord(_ key: String) {
        guard let f = file, let window else { return }
        let api = self.api
        Bg.run({ try api.record(f.id, key) }, { [weak self] r in
            guard let self else { return }
            let dialog = RecordEditDialog(owner: window, record: r, save: { body in try api.editRecord(f.id, key, body) },
                                          done: { [weak self] reply in self?.edited(reply, r.title.isBlank ? r.key : r.title) })
            self.openEditor("record:" + key, dialog)
        }, { [weak self] e in self?.showError(e) })
    }

    /// A shared note's link in an edit form: its page.
    private func openRecord(_ key: String) { go(.recordPage(key)) }

    private func openEditor(_ id: String, _ dialog: NSWindowController & Presentable) {
        openEditors[id] = dialog
        dialog.onClose = { [weak self, weak dialog] in
            guard let self, let dialog, self.openEditors[id] === dialog else { return }
            self.openEditors[id] = nil
        }
        presenter(dialog)
    }

    private func edited(_ reply: JsonObject, _ who: String) {
        watcher.saw(Model.num(reply, "revision"))
        let changes = Model.list(reply, "changes") { Model.str($0, "field") }
        toast.show(changes.isEmpty ? "No changes." : "Updated " + who + ": " + labels(changes).joined(separator: ", ")
                   + ". Save the file (⌘S) to write it.", error: false)
        refreshAll(forceImages: false)
    }

    private func labels(_ keys: [String]) -> [String] {
        var out: [String] = []
        let defs = api.cachedFields  // cached after the first edit; keys are fine otherwise
        for k in keys {
            var label = EventKinds.describeChange(k)
            if let defs {
                for d in defs.person where d.key == k { label = d.label }
                for d in defs.family where d.key == k { label = d.label }
            }
            let l = label.lowercased()
            if !out.contains(l) { out.append(l) }
        }
        return out
    }

    private func withPerson(_ key: String, _ then: @escaping @MainActor (Model.Person) -> Void) {
        guard let f = file else { return }
        if let p = currentPerson, p.key.caseInsensitiveCompare(key) == .orderedSame {
            then(p)
            return
        }
        let api = self.api
        Bg.run({ try api.person(f.id, key) }, then, { [weak self] e in self?.showError(e) })
    }

    public func addRelative(_ key: String, _ relation: String?) {
        guard let f = file, let window else { return }
        let api = self.api
        withPerson(key) { [weak self] p in
            Bg.run({ try api.fields() }, { [weak self] defs in
                guard let self else { return }
                RelativeDialogs.AddRelative(owner: window, images: self.images, person: p, relation: relation, dates: defs.dates,
                                            adder: { rel, name, sex, fields, fam in
                                                try api.addRelative(f.id, key, relation: rel ?? "", name: name, sex: sex,
                                                                    fields: fields, family: fam)
                                            },
                                            done: { [weak self] o in self?.related(o) }).present()
            }, { [weak self] e in self?.showError(e) })
        }
    }

    private func newPerson() {
        guard let f = file, let window else { return }
        let api = self.api
        Bg.run({ try api.fields() }, { [weak self] defs in
            guard let self else { return }
            RelativeDialogs.AddRelative(owner: window, images: self.images, person: nil, relation: nil, dates: defs.dates,
                                        adder: { _, name, sex, fields, _ in try api.addPerson(f.id, name: name, sex: sex, fields: fields) },
                                        done: { [weak self] o in self?.related(o) }).present()
        }, { [weak self] e in self?.showError(e) })
    }

    public func linkExisting(_ key: String) {
        guard let f = file, let window else { return }
        let api = self.api
        withPerson(key) { [weak self] p in
            guard let self else { return }
            RelativeDialogs.Link(owner: window, images: self.images, person: p,
                                 search: { q in try api.people(f.id, q: q, sort: "name", limit: 300) },
                                 linker: { person, rel in try api.link(f.id, key, person: person, as: rel) },
                                 done: { [weak self] o in self?.related(o) }).present()
        }
    }

    public func unlink(_ person: Model.Person, _ relative: Model.Relative) {
        guard let f = file else { return }
        let api = self.api
        alert("Unlink " + relative.person.displayName + "?", RelativeDialogs.unlinkQuestion(person.summary, relative),
              style: .informational, buttons: ["Unlink", "Cancel"], cancel: 1) { [weak self] r in
            guard r == 0 else { return }
            Bg.run({ try api.unlink(f.id, person.key, path: relative.unlinkPath) }, { [weak self] o in self?.related(o) },
                   { [weak self] e in self?.showError(e) })
        }
    }

    /// After add, link or unlink: say what happened and refresh.
    private func related(_ o: Model.Outcome) {
        watcher.saw(o.revision)
        let newPerson = o.person
        let added = newPerson != nil && (currentPerson == nil || newPerson!.key.caseInsensitiveCompare(currentPerson!.key) != .orderedSame)
        toast.show(o.message.isBlank ? "Done." : o.message, error: false,
                   action: added ? "Open " + newPerson!.summary.given : nil,
                   added ? { [weak self] in self?.openPerson(newPerson!.key) } : nil)
        refreshAll(forceImages: false)
    }

    /// The toolbar's Relatives menu, filled each time it opens.
    private func fillRelatives(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let key = current.personKey else { return }
        for r in RelativeDialogs.relations {
            menu.addItem(item("Add " + r.label.lowercased() + "…") { [weak self] in self?.addRelative(key, r.code) })
        }
        menu.addItem(.separator())
        let link = item("Link an existing person…") { [weak self] in self?.linkExisting(key) }
        link.image = Icons.image("link", 14)
        menu.addItem(link)
        if isPersonPage, let p = currentPerson, !p.relatives().isEmpty {
            let unlink = NSMenuItem(title: "Unlink", action: nil, keyEquivalent: "")
            unlink.image = Icons.image("unlink", 14)
            let sub = NSMenu()
            for r in p.relatives() {
                sub.addItem(item(r.role + ": " + r.person.displayName + "…") { [weak self] in self?.unlink(p, r) })
            }
            unlink.submenu = sub
            menu.addItem(unlink)
        }
    }

    // ---- other page actions ------------------------------------------------------------------

    public func showPhotos(_ photos: [Model.Photo], _ index: Int, _ title: String) {
        guard !photos.isEmpty, let window else { return }
        PhotoViewer(owner: window, images: images, photos: photos, index: index, title: title).show()
    }

    public func openExternally(_ url: String, _ name: String) {
        let api = self.api
        Bg.run({ () throws -> URL in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gedcom-shell-media")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let safe = name.replacingOccurrences(of: "[^\\p{L}\\p{N}._ -]", with: "_", options: .regularExpression)
            let target = dir.appendingPathComponent(safe.isBlank ? "media" : safe)
            try api.bytes(url).write(to: target)
            return target
        }, { target in NSWorkspace.shared.open(target) }, { [weak self] e in self?.showError(e) })
    }

    public func resolve(_ key: String) {
        guard let id = file?.id else { return }
        let api = self.api
        Bg.run({ () throws -> Place in
            do {
                _ = try api.person(id, key)
                return .personPage(key)
            } catch let e as DaemonClient.ApiException where e.status == 404 {}
            do {
                _ = try api.family(id, key)
                return .familyPage(key)
            } catch let e as DaemonClient.ApiException where e.status == 404 {}
            _ = try api.record(id, key)
            return .recordPage(key)
        }, { [weak self] p in self?.go(p) }, { [weak self] e in
            self?.toast.show(Api.status(e) == 404 ? "There is no person, family or record " + key + " in this file." : Api.message(e),
                             error: true)
        })
    }

    public func personMenu(_ view: NSView, _ event: NSEvent, _ p: Model.PersonSummary, _ context: Model.Person?,
                           _ relative: Model.Relative?) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let first = p.given.isBlank ? p.displayName : String(p.given.stripped.split(whereSeparator: { $0.isWhitespace }).first ?? "")
        menu.addItem(item("Open " + p.displayName) { [weak self] in self?.openPerson(p.key) })
        menu.addItem(item("Ancestors of " + first) { [weak self] in self?.go(.ancestors(p.key, depth: 4)) })
        menu.addItem(item("Descendants of " + first) { [weak self] in self?.go(.descendants(p.key, depth: 3)) })
        menu.addItem(.separator())
        menu.addItem(item("Edit " + first + "…") { [weak self] in self?.editPerson(p.key) })
        menu.addItem(item("Add a relative of " + first + "…") { [weak self] in self?.addRelative(p.key, nil) })
        if let context, let relative {
            menu.addItem(.separator())
            let u = item("Unlink " + first + " from " + context.summary.given + "…") { [weak self] in self?.unlink(context, relative) }
            u.image = Icons.image("unlink", 14)
            menu.addItem(u)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    func showError(_ e: Error) {
        toast.show(Api.message(e), error: true)
    }

    static func plural(_ n: Int, _ word: String) -> String {
        n == 1 ? "1 " + word : "\(n) " + word + "s"
    }

    /// A question or message as a sheet on the window (Java's `JOptionPane`);
    /// `then` gets the index of the button chosen.
    func alert(_ title: String, _ text: String, style: NSAlert.Style, buttons: [String], cancel: Int? = nil,
               _ then: @escaping (Int) -> Void) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = style
        for (i, b) in buttons.enumerated() {
            let button = a.addButton(withTitle: b)
            if i == cancel { button.keyEquivalent = "\u{1b}" }
        }
        a.beginSheetModal(for: window!) { r in
            then(r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
        }
    }

    // ---- for tests and screenshots ---------------------------------------------------------

    var page: NSView? { pageHolder.page }
    var crumb: String { crumbText() }
}

/// What the main window needs of an edit form it opens.
@MainActor
protocol Presentable: AnyObject {
    func present()
    var onClose: (() -> Void)? { get set }
}

extension EditDialog: Presentable {}
extension RecordEditDialog: Presentable {}

/// The main area: one page at a time.
@MainActor
final class PageHolder: NSView {
    private(set) var page: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Ui.pageBackground.cgColor }

    func show(_ v: NSView) {
        page?.removeFromSuperview()
        page = v
        Ui.pin(v, in: self)
    }

    var scrollY: CGFloat? { (page as? PageScrollView)?.scrollY ?? (page as? NSScrollView)?.contentView.bounds.origin.y }
}

/// The split view between the sidebar and the content, without a divider line: the
/// sidebar's own glass surface marks the edge, as Finder's does (from microhm-appkit).
final class SeamlessSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 0 }
    override var dividerColor: NSColor { .clear }
    override func drawDivider(in rect: NSRect) {}
}
