import AppKit

/// The home screen lives outside the text storage and never becomes document content.
final class EmptyReaderView: NSView, NSSearchFieldDelegate {
    private let icon = NSImageView(image: NSApp.applicationIconImage)
    private let title = NSTextField(labelWithString: "MDLight")
    private let subtitle = NSTextField(labelWithString: "Open a file or start writing.")
    private let heading = NSTextField(labelWithString: "Recent Markdown")
    private let count = NSTextField(labelWithString: "")
    private let search = NSSearchField()
    private let list = NSScrollView()
    private let rows = FlippedView()
    private let empty = NSTextField(labelWithString: "")
    private let write: NSButton
    private let openFile: NSButton
    private var files: [RecentMarkdownFile] = []
    private var groups: [RecentMarkdownFile.Folder] = []
    private var collapsed = Set<URL>()
    private var loadID = 0

    override var isFlipped: Bool { true }

    init(target: MarkdownWindowController) {
        write = NSButton(title: "Start Writing", target: target, action: #selector(MarkdownWindowController.selectEditorMode(_:)))
        openFile = NSButton(title: "Open File…", target: NSDocumentController.shared, action: #selector(NSDocumentController.openDocument(_:)))
        super.init(frame: .zero)
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 28, weight: .bold)
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        for (button, symbol) in [(write, "square.and.pencil"), (openFile, "folder")] {
            button.controlSize = .large
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        }
        openFile.bezelColor = .controlAccentColor
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        count.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        count.textColor = .secondaryLabelColor
        search.placeholderString = "Filter files and folders"
        search.setAccessibilityLabel("Filter recent Markdown files")
        search.sendsWholeSearchString = true
        search.delegate = self
        search.target = self
        search.action = #selector(openFirst)
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.drawsBackground = false
        list.documentView = rows
        rows.autoresizingMask = [.width]
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: 14)
        for view in [icon, title, subtitle, write, openFile, heading, count, search, list, empty] { addSubview(view) }
        NotificationCenter.default.addObserver(self, selector: #selector(loadFiles), name: RecentDocumentsStore.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(loadFiles), name: NSWindow.didBecomeKeyNotification, object: target.window)
        loadFiles()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func loadFiles() {
        loadID += 1
        let request = loadID
        // A recent file might live on an unavailable volume. Never block the window on it.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let files = RecentDocumentsStore.markdownFiles()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadID == request else { return }
                self.files = files
                self.reload()
            }
        }
    }

    override func layout() {
        super.layout()
        let width = min(760, max(0, bounds.width - 80))
        let x = floor((bounds.width - width) / 2)
        let y = min(66, floor(bounds.height * 0.075))
        icon.frame = NSRect(x: x - 5, y: y, width: 70, height: 70)
        title.frame = NSRect(x: x + 76, y: y + 6, width: 200, height: 35)
        subtitle.frame = NSRect(x: x + 77, y: y + 43, width: 260, height: 20)
        write.frame = NSRect(x: x + width - 298, y: y + 16, width: 148, height: 38)
        openFile.frame = NSRect(x: x + width - 140, y: y + 16, width: 140, height: 38)
        let top = y + (bounds.height < 500 ? 90 : 116)
        heading.sizeToFit()
        heading.setFrameOrigin(NSPoint(x: x, y: top + 2))
        count.frame = NSRect(x: heading.frame.maxX + 6, y: top + 6, width: 46, height: 20)
        search.frame = NSRect(x: x + width - 225, y: top, width: 225, height: 26)
        list.frame = NSRect(x: x, y: top + 42, width: width, height: max(0, bounds.height - top - 66))
        empty.frame = NSRect(x: x, y: list.frame.minY + 36, width: width, height: 22)
        rows.frame.size.width = list.contentSize.width
        var rowY: CGFloat = 0
        for case let row as RecentRow in rows.subviews {
            if row.folder && rowY > 0 { rowY += 14 }
            row.frame = NSRect(x: 0, y: rowY, width: list.contentSize.width, height: row.folder ? 38 : 40)
            row.autoresizingMask = [.width]
            rowY += row.frame.height + 2
        }
        rows.frame.size = NSSize(width: list.contentSize.width, height: rowY)
    }

    func controlTextDidChange(_ obj: Notification) {
        collapsed.removeAll()
        reload()
        rows.scroll(.zero)
    }

    private func reload() {
        rows.subviews.forEach { $0.removeFromSuperview() }
        groups = RecentMarkdownFile.grouped(files, matching: search.stringValue)
        let total = groups.reduce(0) { $0 + $1.files.count }
        count.stringValue = "\(total)"
        empty.isHidden = total != 0
        empty.stringValue = files.isEmpty ? "Markdown files you open will appear here, grouped by folder." : "No files or folders match your search."
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        for group in groups {
            let folded = collapsed.contains(group.url)
            let parent = (group.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            let header = RecentRow(url: group.url, folder: true, detail: parent, symbol: folded ? "chevron.right" : "chevron.down")
            header.target = self
            header.action = #selector(toggleFolder(_:))
            rows.addSubview(header)
            if folded { continue }
            for file in group.files {
                let time = file.opened.map { Date().timeIntervalSince($0) < 60 ? "Just now" : formatter.localizedString(for: $0, relativeTo: Date()) }
                let row = RecentRow(url: file.url, folder: false, detail: time ?? "", symbol: "chevron.right")
                row.target = self
                row.action = #selector(openRow(_:))
                rows.addSubview(row)
            }
        }
        needsLayout = true
    }

    @objc private func toggleFolder(_ sender: RecentRow) {
        if !collapsed.insert(sender.url).inserted { collapsed.remove(sender.url) }
        reload()
    }

    @objc private func openFirst() {
        if !search.stringValue.isEmpty, let first = groups.first?.files.first { open(first.url) }
    }

    @objc private func openRow(_ sender: RecentRow) { open(sender.url) }

    private func open(_ url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] document, alreadyOpen, error in
            if let error {
                NSAlert(error: error).runModal()
                self?.loadFiles()
            } else if alreadyOpen {
                RecentDocumentsStore.note(url)
                document?.showWindows()
            }
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class RecentRow: NSButton {
    let url: URL
    let folder: Bool
    private let name: NSTextField
    private let detail: NSTextField
    private let glyph: NSImageView
    private let arrow: NSImageView
    private var hover = false
    private var tracking: NSTrackingArea?

    init(url: URL, folder: Bool, detail: String, symbol: String) {
        self.url = url
        self.folder = folder
        name = NSTextField(labelWithString: url.lastPathComponent)
        self.detail = NSTextField(labelWithString: detail)
        glyph = NSImageView(image: NSImage(systemSymbolName: folder ? "folder.fill" : "doc.text", accessibilityDescription: nil) ?? NSImage())
        arrow = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setAccessibilityLabel(url.lastPathComponent + " " + detail)
        toolTip = url.path
        name.lineBreakMode = .byTruncatingMiddle
        name.font = .systemFont(ofSize: 14, weight: folder ? .semibold : .regular)
        self.detail.font = .systemFont(ofSize: 12)
        self.detail.textColor = .secondaryLabelColor
        self.detail.lineBreakMode = .byTruncatingMiddle
        glyph.contentTintColor = folder ? .controlAccentColor : .secondaryLabelColor
        arrow.contentTintColor = .tertiaryLabelColor
        for view in [glyph, name, self.detail, arrow] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func layout() {
        super.layout()
        let x: CGFloat = folder ? 12 : 38
        glyph.frame = NSRect(x: x, y: bounds.midY - 10, width: 20, height: 20)
        arrow.frame = NSRect(x: bounds.width - 29, y: bounds.midY - 8, width: 14, height: 16)
        let available = max(0, bounds.width - x - 80)
        let nameWidth = min(available * (folder ? 0.48 : 0.74), ceil(name.intrinsicContentSize.width) + 10)
        name.frame = NSRect(x: x + 28, y: bounds.midY - 10, width: nameWidth, height: 20)
        detail.frame = NSRect(x: name.frame.maxX + 10, y: bounds.midY - 9, width: max(0, available - nameWidth), height: 18)
        detail.alignment = folder ? .left : .right
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if hover || isHighlighted || folder {
            let tint = hover || isHighlighted ? NSColor.controlAccentColor.withAlphaComponent(0.10) : NSColor.quaternaryLabelColor.withAlphaComponent(0.06)
            tint.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        }
    }
}
