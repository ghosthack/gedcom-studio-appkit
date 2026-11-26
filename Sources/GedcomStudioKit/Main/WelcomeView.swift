import AppKit

/// Shown when no file is chosen: the app's mark, a way to open a file, and the
/// files open in the daemon or opened lately.
@MainActor
enum WelcomeView {

    static func build(_ files: Model.Files, _ actions: Actions) -> NSView {
        let page = Ui.stack(26)

        let hero = Ui.stack(10)
        let icon = NSImageView(image: AppIcon.image(112))
        Ui.fixedSize(icon, 112, 112)
        hero.addCentered(icon)
        let title = Ui.title(MainWindow.appName)
        title.alignment = .center
        hero.add(title)
        let sub = Ui.mutedLabel("Browse and edit GEDCOM family trees. Your edits are kept by the gedcom-shell daemon until you save them.")
        sub.alignment = .center
        hero.add(sub)
        weak var a = actions
        let open = Ui.button("Open a GEDCOM file…", "folderOpen") { a?.chooseFile() }
        open.keyEquivalent = "\r"
        hero.addCentered(open)
        page.add(hero)

        if !files.open.isEmpty {
            let list = Ui.stack(4)
            for f in files.open {
                var detail = ["\(f.people) people", "\(f.families) families"]
                if f.dirtyCount > 0 { detail.append(f.dirtyCount == 1 ? "1 unsaved edit" : "\(f.dirtyCount) unsaved edits") }
                list.add(fileRow(f.name, f.path, detail.joined(separator: "  ·  "), enabled: true, dirty: f.dirtyCount > 0,
                                 open: { a?.openFile(f.path) }, forget: nil))
            }
            page.add(Ui.section("Open in the daemon", "folderOpen", list))
        }
        let recent = files.recent.filter { !$0.open }
        if !recent.isEmpty {
            let list = Ui.stack(4)
            for r in recent {
                list.add(fileRow(r.name, r.path, r.exists ? "" : "Missing: the file is no longer there", enabled: r.exists, dirty: false,
                                 open: r.exists ? { a?.openFile(r.path) } : nil, forget: { a?.forget(r.id) }))
            }
            page.add(Ui.section("Recent files", "refresh", list))
        }
        if files.open.isEmpty && recent.isEmpty {
            let hint = Ui.mutedLabel("No files yet. Open one with File ▸ Open… (⌘O), or drop a .ged path on the command line.")
            hint.alignment = .center
            page.add(hint)
        }
        return Ui.page(page, maxWidth: 680, top: 56)
    }

    private static func fileRow(_ name: String, _ path: String, _ detail: String, enabled: Bool, dirty: Bool,
                                open: (() -> Void)?, forget: (() -> Void)?) -> NSView {
        let row = FileRow(frame: .zero)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.canOpen = open != nil
        let icon = NSImageView(image: Icons.tinted("file", 22, enabled ? Ui.accent : Ui.muted))
        Ui.fixedSize(icon, 22, 22)
        let n = Ui.label(name)
        n.font = Ui.font(0, bold: true)
        if !enabled { n.textColor = Ui.muted }
        let lines = Ui.stack(1, [n, Ui.small(path)])
        if !detail.isBlank {
            let d = Ui.small(detail)
            if dirty { d.textColor = Ui.warning }
            if !enabled { d.textColor = Ui.danger }
            lines.add(d)
        }
        var views: [NSView] = [icon, lines]
        if let forget {
            views.append(Ui.toolButton("close", 12, "Remove from the recent list", forget))
        }
        let h = Ui.row(12, views)
        h.alignment = .centerY
        lines.setContentHuggingPriority(.defaultLow, for: .horizontal)
        Ui.pin(h, in: row, NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        if let open {
            row.onClick = open
            row.toolTip = "Open " + path
        }
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.button)
        row.setAccessibilityLabel(name)
        return row
    }

    final class FileRow: HoverView {
        var canOpen = false
        override func draw(_ dirtyRect: NSRect) {
            if hover && canOpen {
                Ui.cardHover.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
            }
        }
    }
}
