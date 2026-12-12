import AppKit

/// The draft stays alive across file watcher updates, navigation and panel toggles.
final class CommentsPanel: NSView, NSTextViewDelegate {
    var onNew: (() -> Void)?
    var onClose: (() -> Void)?
    var onJump: ((LocatedComment) -> Void)?
    var onSave: ((ReviewComment?, ReviewComment?) -> Bool)?
    var onCopy: (() -> Void)?

    var needsFileSave = false {
        didSet {
            hint.stringValue = needsFileSave ? "Save the file (⌘S) to share changes" : "Stored in the Markdown file"
            saveStatus.isHidden = !needsFileSave
            needsLayout = true
        }
    }
    private let saveStatus = NSTextField(labelWithString: "Save with ⌘S for agents to see edits")
    private let title = NSTextField(labelWithString: "Comments")
    private let add = NSButton()
    private let close = NSButton()
    private let filter = NSSegmentedControl(labels: ["Open", "Resolved"], trackingMode: .selectOne, target: nil, action: nil)
    private let scroll = NSScrollView()
    private let content = FlippedView()
    private let placeholder = NSTextField(wrappingLabelWithString: "")
    private let copyButton = NSButton(title: "Copy for Agent", target: nil, action: nil)
    private let composer = NSView()
    private let context = NSTextField(labelWithString: "")
    private let inputScroll = NSTextView.scrollableTextView()
    private var input: NSTextView { inputScroll.documentView as! NSTextView }
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private let submit = NSButton(title: "Comment", target: nil, action: nil)
    private let hint = NSTextField(labelWithString: "Stored in the Markdown file")
    private var draft: ReviewComment?
    private var editing: ReviewComment?
    private var comments: [LocatedComment] = []
    private var cards: [CommentCard] = []
    private var selectedID: String?
    var palette = ReaderPalette.palette(for: .system) {
        didSet { needsDisplay = true }
    }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        for (button, symbol, label, action) in [
            (add, "plus", "Add comment (⌘⇧M)", #selector(addClicked)),
            (close, "xmark", "Close comments", #selector(closeClicked))
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.toolTip = label
            button.target = self
            button.action = action
        }
        filter.selectedSegment = 0
        filter.segmentDistribution = .fillEqually
        filter.target = self
        filter.action = #selector(rebuild)
        scroll.documentView = content
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        content.addSubview(placeholder)
        copyButton.target = self
        copyButton.action = #selector(copyOpen)
        copyButton.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        copyButton.imagePosition = .imageLeading
        copyButton.toolTip = "Copy the file path, quotes and open comments to the clipboard"
        saveStatus.font = .systemFont(ofSize: 12, weight: .medium)
        saveStatus.alignment = .center
        saveStatus.textColor = .secondaryLabelColor
        saveStatus.isHidden = true
        for view in [title, add, close, filter, scroll, copyButton, saveStatus] { addSubview(view) }

        context.font = .systemFont(ofSize: 13, weight: .medium)
        context.lineBreakMode = .byTruncatingTail
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        inputScroll.borderType = .bezelBorder
        inputScroll.autohidesScrollers = true
        input.isRichText = false
        input.allowsUndo = true
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.textContainerInset = NSSize(width: 4, height: 7)
        input.font = .systemFont(ofSize: 14)
        input.setAccessibilityLabel("Comment text")
        input.delegate = self
        cancel.target = self
        cancel.action = #selector(cancelDraft)
        submit.target = self
        submit.action = #selector(saveDraft)
        submit.bezelColor = .controlAccentColor
        submit.keyEquivalent = "\r"
        submit.keyEquivalentModifierMask = [.command]
        submit.toolTip = "Save comment (⌘Return)"
        for view in [context, inputScroll, hint, cancel, submit] { composer.addSubview(view) }
        composer.isHidden = true
        content.addSubview(composer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        palette.background.setFill()
        bounds.fill()
        palette.foreground.withAlphaComponent(0.035).setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        title.frame = NSRect(x: 16, y: 17, width: w - 96, height: 22)
        close.frame = NSRect(x: w - 39, y: 13, width: 28, height: 28)
        add.frame = close.frame.offsetBy(dx: -32, dy: 0)
        filter.frame = NSRect(x: 14, y: 51, width: w - 28, height: 26)
        scroll.frame = NSRect(x: 0, y: 88, width: w, height: max(0, bounds.height - (needsFileSave ? 164 : 142)))
        saveStatus.frame = NSRect(x: 10, y: bounds.height - 65, width: w - 20, height: 18)
        copyButton.frame = NSRect(x: 14, y: bounds.height - 44, width: w - 28, height: 32)
        let width = scroll.contentSize.width - 28
        var y: CGFloat = 0
        if !composer.isHidden {
            composer.frame = NSRect(x: 14, y: 0, width: width, height: 174)
            context.frame = NSRect(x: 0, y: 151, width: width, height: 20)
            inputScroll.frame = NSRect(x: 0, y: 56, width: width, height: 90)
            hint.frame = NSRect(x: 0, y: 36, width: width, height: 16)
            cancel.frame = NSRect(x: width - 190, y: 0, width: 80, height: 30)
            submit.frame = NSRect(x: width - 106, y: 0, width: 106, height: 30)
            y = 188
        }
        placeholder.frame = NSRect(x: 30, y: 36, width: width - 32, height: 86)
        for card in cards {
            card.sizeToWidth(width)
            card.setFrameOrigin(NSPoint(x: 14, y: y))
            y += card.frame.height + 10
        }
        content.frame.size = NSSize(width: scroll.contentSize.width, height: max(y, scroll.contentSize.height))
    }

    func update(_ items: [LocatedComment]) {
        comments = items
        rebuild()
    }

    @objc private func rebuild() {
        let count = comments.filter { $0.note.status == .open }.count
        filter.setLabel("Open  \(count)", forSegment: 0)
        filter.setLabel("Resolved  \(comments.count - count)", forSegment: 1)
        copyButton.isEnabled = count > 0
        cards.forEach { $0.removeFromSuperview() }
        cards = []
        let status: ReviewComment.Status = filter.selectedSegment == 0 ? .open : .resolved
        for item in comments.reversed() where item.note.status == status {
            let card = CommentCard(item: item, selected: selectedID == item.note.id, palette: palette)
            card.onJump = { [weak self] in self?.onJump?(item) }
            card.onEdit = { [weak self] in self?.compose(item.note, editing: true) }
            card.onDelete = { [weak self] in self?.confirmDelete(item.note) }
            card.onToggle = { [weak self] in
                var changed = item.note
                changed.status = status == .open ? .resolved : .open
                _ = self?.onSave?(item.note, changed)
            }
            content.addSubview(card)
            cards.append(card)
        }
        placeholder.isHidden = !cards.isEmpty || draft != nil
        placeholder.stringValue = status == .open
            ? "Select a passage and press ⌘⇧M, or use + to comment on the whole document."
            : "Resolved comments appear here. You can reopen them at any time."
        needsLayout = true
    }

    private func confirmDelete(_ note: ReviewComment) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Remove this comment from the Markdown file?"
        alert.informativeText = "This also removes its agent reply."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] result in
            if result == .alertFirstButtonReturn { _ = self?.onSave?(note, nil) }
        }
    }

    func reveal(_ id: String) {
        selectedID = id
        filter.selectedSegment = 0
        rebuild()
        layoutSubtreeIfNeeded()
        if let card = cards.first(where: { $0.item.note.id == id }) { content.scrollToVisible(card.frame) }
    }

    func compose(_ note: ReviewComment, editing: Bool = false) {
        if draft == nil {
            draft = note
            self.editing = editing ? note : nil
            let quote = note.quote?.components(separatedBy: .newlines).joined(separator: " ")
            context.stringValue = quote.map { "“\($0)”" } ?? "Whole document"
            context.toolTip = note.quote
            input.string = note.text
            submit.title = editing ? "Save" : "Comment"
            submit.isEnabled = !note.text.isEmpty
            composer.isHidden = false
            add.isEnabled = false
            filter.selectedSegment = note.status == .open ? 0 : 1
            rebuild()
        }
        layoutSubtreeIfNeeded()
        content.scrollToVisible(composer.frame)
        window?.makeFirstResponder(input)
    }

    @objc private func cancelDraft() {
        draft = nil
        editing = nil
        input.string = ""
        add.isEnabled = true
        composer.isHidden = true
        rebuild()
    }

    @objc private func saveDraft() {
        guard var note = draft else { return }
        note.text = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.text.isEmpty, onSave?(editing, note) == true else { return }
        cancelDraft()
        if note.status == .open { reveal(note.id) }
    }

    func textDidChange(_ notification: Notification) {
        submit.isEnabled = !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancelDraft(); return true }
        return false
    }

    @objc private func addClicked() { onNew?() }
    @objc private func closeClicked() { onClose?() }
    @objc private func copyOpen() {
        onCopy?()
        copyButton.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.copyButton.title = "Copy for Agent" }
    }
}

private final class CommentCard: NSView {
    let item: LocatedComment
    var onJump: (() -> Void)?
    var onEdit: (() -> Void)?
    var onToggle: (() -> Void)?
    var onDelete: (() -> Void)?
    private let jump = NSButton()
    private let remove = NSButton()
    private let edit = NSButton()
    private let toggle = NSButton()
    private var fields: [NSTextField] = []
    private let palette: ReaderPalette
    private let selected: Bool
    override var isFlipped: Bool { true }

    init(item: LocatedComment, selected: Bool, palette: ReaderPalette) {
        self.item = item
        self.selected = selected
        self.palette = palette
        super.init(frame: .zero)
        let note = item.note
        let location = note.section ?? note.line.map { "Line \($0)" } ?? "Document"
        jump.title = item.previewRange == nil && note.quote != nil ? "Passage changed" : location
        jump.isEnabled = item.previewRange != nil
        jump.font = .systemFont(ofSize: 12, weight: .semibold)
        jump.alignment = .left
        jump.cell?.lineBreakMode = .byTruncatingTail
        jump.contentTintColor = palette.link
        jump.toolTip = jump.isEnabled ? "Show passage" : nil
        edit.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit comment")
        edit.imagePosition = .imageOnly
        edit.toolTip = "Edit comment"
        remove.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Remove resolved comment")
        remove.imagePosition = .imageOnly
        remove.isHidden = note.status != .resolved
        remove.toolTip = "Remove from file…"
        toggle.title = note.status == .open ? "Resolve" : "Reopen"
        toggle.font = .systemFont(ofSize: 12, weight: .medium)
        toggle.contentTintColor = palette.link
        for (button, selector) in [(jump, #selector(jumpClicked)), (edit, #selector(editClicked)), (remove, #selector(deleteClicked)), (toggle, #selector(toggleClicked))] {
            button.isBordered = false
            button.target = self
            button.action = selector
            addSubview(button)
        }
        if let quote = note.quote { append("“\(quote)”", color: palette.secondary, size: 12, lines: 3) }
        append(note.text, color: palette.foreground, size: 14)
        if let reply = note.reply, !reply.isEmpty {
            append("Agent reply", color: palette.link, size: 12)
            append(reply, color: palette.foreground, size: 13)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func append(_ text: String, color: NSColor, size: CGFloat, lines: Int = 0) {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size)
        field.textColor = color
        field.maximumNumberOfLines = lines
        field.isSelectable = true
        if lines > 0 { field.toolTip = text }
        fields.append(field)
        addSubview(field)
    }

    func sizeToWidth(_ width: CGFloat) {
        jump.frame = NSRect(x: 11, y: 8, width: width - 54, height: 22)
        edit.frame = NSRect(x: width - 34, y: 7, width: 24, height: 24)
        var y: CGFloat = 35
        for field in fields {
            var rect = NSRect(x: 10, y: y, width: width - 20, height: .greatestFiniteMagnitude)
            rect.size.height = ceil(field.cell?.cellSize(forBounds: rect).height ?? 20)
            field.frame = rect
            y += rect.height + 8
        }
        remove.frame = NSRect(x: 10, y: y, width: 22, height: 22)
        toggle.frame = NSRect(x: width - 77, y: y, width: 68, height: 22)
        frame.size = NSSize(width: width, height: y + 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        palette.background.setFill()
        path.fill()
        (selected ? palette.link : NSColor.separatorColor).setStroke()
        path.stroke()
    }

    @objc private func jumpClicked() { onJump?() }
    @objc private func deleteClicked() { onDelete?() }
    @objc private func editClicked() { onEdit?() }
    @objc private func toggleClicked() { onToggle?() }
}
