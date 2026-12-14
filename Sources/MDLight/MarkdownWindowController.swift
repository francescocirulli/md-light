import AppKit

final class MarkdownWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSToolbarDelegate {
    private weak var markdownDocument: MarkdownDocument?
    private var settings = ReadingSettings.load()
    private var renderWorkItem: DispatchWorkItem?
    private var isApplyingDocumentText = false
    private var headings: [OutlineHeading] = []
    private var blocks: [RenderedBlock] = []
    private var palette = ReaderPalette.palette(for: .system)

    private let rootView = MarkdownRootView()
    private let contentHost = PaneHostView()
    private let editorScrollView = FindScrollView()
    private let editorTextView = FindTrackingTextView()
    private var sourceRuler: MarkdownSourceRuler?
    private var sourceNeedsStyling = true
    private let previewScrollView = FindScrollView()
    private let previewTextView = MarkerTextView()
    private(set) var highlighterMode = false
    private let dividerView = SeparatorView()
    private var outline: ReaderOutline?
    private var emptyReader: EmptyReaderView?
    private var comments: [LocatedComment] = []
    private var commentsPanel: CommentsPanel?
    private var showingComments = false
    private lazy var commentsButton = NSButton(image: symbolImage("text.bubble"), target: self, action: #selector(commentsClicked))
    private var pendingReadingLocation: Int?
    private var renderedImageWidth: CGFloat?
    private var pendingMermaidSources = Set<String>()
    private var subtitle = ""
    private let outlineDividerView = SeparatorView()
    private var findStatus: String?
    private let findMarkerView = FindOverviewMarkerView()
    private var findUpdateWorkItem: DispatchWorkItem?
    private var findCache: (view: ObjectIdentifier, query: String, matches: [NSRange], fractions: [CGFloat]?)?
    private var findNavigationTargets: [ObjectIdentifier: FindNavigationTarget] = [:]
    private var findSearchFieldTargets: [ObjectIdentifier: FindNavigationTarget] = [:]
    private var trackedFindContextID: ObjectIdentifier?
    private var trackedFindQuery: String?
    private var trackedFindSelection = NSRange(location: NSNotFound, length: 0)
    private var trackedFindIndex: Int?

    private var documentFormat: DocumentFormat {
        markdownDocument?.documentFormat ?? .markdown
    }

    private lazy var markdownModeButtons: [NSButton] = ["Preview", "Markdown", "Split"].enumerated().map { index, title in
        let button = ViewModeButton(title: title, target: self, action: #selector(markdownModeChanged(_:)))
        button.tag = index
        button.setButtonType(.toggle)
        button.isBordered = false
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        button.font = font
        button.toolTip = "\(title) (⌘\(index + 1))"
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        button.widthAnchor.constraint(equalToConstant: ceil(width) + 18).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return button
    }

    private lazy var viewModeGroup = NSToolbarItemGroup(
        itemIdentifier: .viewMode,
        images: [symbolImage("eye"), symbolImage("pencil"), symbolImage("rectangle.split.2x1")],
        selectionMode: .selectOne,
        labels: ["Read", "Edit", "Split"],
        target: self,
        action: #selector(viewModeChanged(_:))
    )

    private lazy var highlighterButton: NSButton = {
        let button = NSButton(image: symbolImage("highlighter"), target: self, action: #selector(highlighterToggled(_:)))
        button.setButtonType(.pushOnPushOff)
        button.bezelStyle = .texturedRounded
        return button
    }()

    private lazy var penPopUp: NSPopUpButton = {
        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        popUp.controlSize = .small
        popUp.font = .systemFont(ofSize: 11)
        popUp.toolTip = "Highlight color"
        popUp.setAccessibilityLabel("Highlight color")
        for pen in MarkerPen.pens {
            let item = NSMenuItem(title: pen.name, action: nil, keyEquivalent: "")
            item.image = circleImage(pen.color)
            popUp.menu?.addItem(item)
        }
        popUp.target = self
        popUp.action = #selector(penChanged(_:))
        return popUp
    }()

    private lazy var appearanceButton = NSButton(image: symbolImage("textformat.size"), target: self, action: #selector(appearanceClicked(_:)))

    private var appearancePopover: NSPopover?

    private lazy var fontControl = segmented(ReaderFont.allCases.map(\.rawValue), action: #selector(fontChanged(_:)))
    private lazy var fontSizeControl = segmented(ReadingSettings.fontSizeOptions.map { "\(Int($0))" }, action: #selector(fontSizeChanged(_:)))
    private lazy var widthControl = segmented(ReadingSettings.lineWidthOptions.map(\.title), action: #selector(widthChanged(_:)))
    private lazy var themeControl = segmented(ReaderTheme.allCases.map(\.rawValue), action: #selector(themeChanged(_:)))

    init(markdownDocument: MarkdownDocument) {
        self.markdownDocument = markdownDocument
        if markdownDocument.fileURL == nil && markdownDocument.markdownText.isEmpty {
            settings.mode = .reader
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 720, height: 420)
        window.title = markdownDocument.displayName

        super.init(window: window)

        // Do NOT set self.document here: NSDocument.addWindowController() skips
        // controllers whose document is already set, so nothing would retain this
        // controller and every target/action would silently die.
        window.delegate = self
        setupInterface()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(mermaidDiagramDidRender(_:)),
            name: .mdlightMermaidDidRender,
            object: nil
        )

        applyDocumentText(markdownDocument.markdownText)
        applySettings(renderImmediately: true)
        window.center()
        window.initialFirstResponder = settings.mode == .reader ? previewTextView : editorTextView
    }

    private func installToolbarIfNeeded() {
        guard let window, window.toolbar == nil else { return }
        // AppKit shares item configuration between toolbars with the same identifier.
        let windowToolbar = NSToolbar(identifier: "MDLightToolbar.\(UUID().uuidString)")
        windowToolbar.delegate = self
        windowToolbar.displayMode = .iconOnly
        windowToolbar.allowsUserCustomization = false
        window.toolbar = windowToolbar
        window.toolbarStyle = .unified
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
    }

    func syncTextFromEditor() {
        markdownDocument?.replaceTextFromEditor(editorTextView.string)
    }

    func textDidChange(_ notification: Notification) {
        guard !isApplyingDocumentText else { return }
        findCache = nil
        sourceNeedsStyling = true
        markdownDocument?.replaceTextFromEditor(editorTextView.string)
        scheduleRender()
        scheduleFindOverviewUpdate()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if notification.object as? NSTextView === editorTextView { sourceRuler?.needsDisplay = true }
        scheduleFindOverviewUpdate()
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL else { return false }
        if url.relativeString.hasPrefix("#") {
            let fragment = String(url.relativeString.dropFirst())
            jumpToHeading(named: fragment.removingPercentEncoding ?? fragment)
            return true
        }
        guard url.isFileURL else { return false }
        if DocumentFormat.supportedExtensions.contains(url.pathExtension.lowercased()) {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error {
                    NSAlert(error: error).runModal()
                }
            }
            return true
        }
        NSWorkspace.shared.open(url)
        return true
    }

    func windowDidResize(_ notification: Notification) {
        refreshLayout()
        scheduleFindOverviewUpdate()
    }

    @objc func toggleDocumentToolbar(_ sender: Any?) {
        guard emptyReader == nil, let toolbar = window?.toolbar else { return }
        toolbar.isVisible.toggle()
        refreshLayout()
    }

    @objc func selectReaderMode(_ sender: Any?) {
        setMode(.reader)
    }

    @objc func selectEditorMode(_ sender: Any?) {
        setMode(.editor)
    }

    @objc func selectSplitMode(_ sender: Any?) {
        setMode(.split)
    }

    func setReaderFont(_ font: ReaderFont) {
        settings.font = font
        applySettings(renderImmediately: false)
    }

    func setReaderFontSize(_ fontSize: CGFloat) {
        settings.fontSize = fontSize
        applySettings(renderImmediately: false)
    }

    func setReaderLineWidth(_ lineWidth: CGFloat) {
        settings.lineWidth = lineWidth
        applySettings(renderImmediately: false)
    }

    func setReaderTheme(_ theme: ReaderTheme) {
        settings.theme = theme
        applySettings(renderImmediately: false)
    }

    private func setupInterface() {
        guard let window else { return }

        window.contentView = rootView
        editorScrollView.isHidden = settings.mode == .reader
        previewScrollView.isHidden = settings.mode == .editor
        setupEditor()
        setupPreview()
        for scroll in [editorScrollView, previewScrollView] {
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(paneScrolled(_:)),
                name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            scroll.onFindBarChange = { [weak self] in self?.scheduleFindOverviewUpdate() }
        }
        setupFindOverview()

        contentHost.editorView = editorScrollView
        contentHost.previewView = previewScrollView
        contentHost.dividerView = dividerView
        contentHost.addSubview(outlineDividerView)
        contentHost.addSubview(dividerView)
        contentHost.addSubview(editorScrollView)
        contentHost.addSubview(previewScrollView)
        contentHost.addSubview(findMarkerView)

        rootView.addSubview(contentHost)
    }

    deinit {
        findUpdateWorkItem?.cancel()
        renderWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func paneScrolled(_ notification: Notification) {
        let inSource = notification.object as? NSClipView === editorScrollView.contentView
        if inSource { sourceRuler?.needsDisplay = true }
        if !inSource && documentFormat == .markdown { previewTextView.updateCopyButtons() }
        guard let outline, !outline.isHidden, !headings.isEmpty else { return }
        if (settings.mode == .reader && inSource) || (settings.mode == .editor && !inSource) { return }
        let view = inSource ? editorTextView : previewTextView
        outline.track(location: topLocation(in: view), inSource: inSource)
    }

    private func topLocation(in view: NSTextView) -> Int {
        guard let manager = view.layoutManager, let container = view.textContainer,
              let storage = view.textStorage, storage.length > 0 else { return 0 }
        let y = max(0, view.visibleRect.minY - view.textContainerOrigin.y + 24)
        return manager.characterIndex(for: NSPoint(x: 0, y: y), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        documentFormat == .markdown
            ? [.outline, .viewMode, .highlighter, .comments, .flexibleSpace, .find, .appearance]
            : [.viewMode, .flexibleSpace, .find, .appearance]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.outline, .viewMode, .highlighter, .comments, .find, .appearance, .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .outline:
            return imageToolbarItem(itemIdentifier, symbol: "sidebar.left", label: "Outline", action: #selector(outlineItemClicked(_:)))
        case .viewMode:
            if documentFormat == .markdown {
                let item = NSToolbarItem(itemIdentifier: itemIdentifier)
                item.label = "Document View"
                item.visibilityPriority = .high
                let stack = NSStackView(views: markdownModeButtons)
                stack.spacing = 2
                stack.setAccessibilityLabel("Document view")
                item.view = stack
                let overflow = NSMenuItem(title: item.label, action: nil, keyEquivalent: "")
                let menu = NSMenu(title: item.label)
                menu.addItem(withTitle: "Preview", action: #selector(selectReaderMode(_:)), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Markdown", action: #selector(selectEditorMode(_:)), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Split", action: #selector(selectSplitMode(_:)), keyEquivalent: "").target = self
                overflow.submenu = menu
                item.menuFormRepresentation = overflow
                return item
            }
            viewModeGroup.label = "View"
            for (item, tip) in zip(viewModeGroup.subitems, ["Reader (⌘1)", "Editor (⌘2)", "Split (⌘3)"]) {
                item.toolTip = tip
            }
            return viewModeGroup
        case .comments:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Comments"
            commentsButton.imagePosition = .imageLeading
            commentsButton.setAccessibilityLabel("Comments")
            commentsButton.toolTip = "Show comments or comment on selected text (⌘⇧M)"
            item.view = commentsButton
            return item
        case .highlighter:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Highlighter"
            item.toolTip = "Highlighter mode: select text to highlight it"
            let stack = NSStackView(views: [highlighterButton, penPopUp])
            stack.orientation = .horizontal
            stack.spacing = 2
            item.view = stack
            return item
        case .find:
            return imageToolbarItem(itemIdentifier, symbol: "magnifyingglass", label: "Find", action: #selector(findItemClicked(_:)))
        case .appearance:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Appearance"
            item.toolTip = "Font, size, width, and theme"
            item.view = appearanceButton
            return item
        default:
            return nil
        }
    }

    private func imageToolbarItem(_ identifier: NSToolbarItem.Identifier, symbol: String, label: String, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.image = symbolImage(symbol)
        item.label = label
        item.toolTip = label
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }

    private func symbolImage(_ name: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: name) ?? NSImage()
    }

    private func appearancePopoverContent() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)

        for control in [fontControl, fontSizeControl, widthControl, themeControl] {
            control.widthAnchor.constraint(equalToConstant: 288).isActive = true
            control.segmentDistribution = .fillEqually
        }
        stack.addArrangedSubview(popoverRow("Font", fontControl))
        stack.addArrangedSubview(popoverRow("Size", fontSizeControl))
        stack.addArrangedSubview(popoverRow("Width", widthControl))
        stack.addArrangedSubview(popoverRow("Theme", themeControl))
        stack.layoutSubtreeIfNeeded()
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        return stack
    }

    private func popoverRow(_ title: String, _ control: NSView) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8

        control.setAccessibilityLabel(title)
        let field = label(title)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        row.addArrangedSubview(field)
        row.addArrangedSubview(control)
        return row
    }

    @objc private func outlineItemClicked(_ sender: Any?) {
        toggleOutline()
    }

    @objc private func viewModeChanged(_ sender: NSToolbarItemGroup) {
        setMode(ReadingMode(rawValue: sender.selectedIndex) ?? .reader)
    }

    @objc private func markdownModeChanged(_ sender: NSButton) {
        sender.state = .on
        setMode(ReadingMode(rawValue: sender.tag) ?? .reader)
    }

    @objc private func highlighterToggled(_ sender: NSButton) {
        highlighterMode = sender.state == .on
        updateHighlighterPresentation()
    }

    @objc private func penChanged(_ sender: NSPopUpButton) {
        let index = max(0, sender.indexOfSelectedItem)
        settings.markerPenName = MarkerPen.pens[min(index, MarkerPen.pens.count - 1)].name
        settings.save()
        updateHighlighterPresentation()
    }

    private func updateHighlighterPresentation() {
        let supportsHighlighting = documentFormat == .markdown
        if !supportsHighlighting {
            highlighterMode = false
        }
        highlighterButton.isEnabled = supportsHighlighting
        penPopUp.isEnabled = supportsHighlighting
        let pen = MarkerPen.pen(named: settings.markerPenName)
        highlighterButton.contentTintColor = highlighterMode ? pen.color.blended(withFraction: 0.35, of: .black) : nil
        previewTextView.highlighterCursor = highlighterMode ? highlighterCursor(for: pen) : nil
        if let window {
            window.invalidateCursorRects(for: previewTextView)
        }
    }

    private func highlighterCursor(for pen: MarkerPen) -> NSCursor {
        let configuration = NSImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        let base = symbolImage("highlighter").withSymbolConfiguration(configuration) ?? symbolImage("highlighter")
        let tinted = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            (pen.color.blended(withFraction: 0.4, of: .black) ?? pen.color).set()
            rect.fill(using: .sourceAtop)
            return true
        }
        // Hot spot at the marker tip (lower left of the symbol).
        return NSCursor(image: tinted, hotSpot: NSPoint(x: 3, y: tinted.size.height - 3))
    }

    private func circleImage(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            let oval = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            color.setFill()
            oval.fill()
            NSColor.black.withAlphaComponent(0.25).setStroke()
            oval.stroke()
            return true
        }
    }

    @objc private func findItemClicked(_ sender: Any?) {
        let target = activeFindContext.textView
        window?.makeFirstResponder(target)
        let proxy = NSMenuItem()
        proxy.tag = NSTextFinder.Action.showFindInterface.rawValue
        target.performTextFinderAction(proxy)
        scheduleFindOverviewUpdate()
    }

    @objc private func appearanceClicked(_ sender: NSButton) {
        let popover: NSPopover
        if let appearancePopover {
            popover = appearancePopover
        } else {
            popover = NSPopover()
            popover.behavior = .transient
            let controller = NSViewController()
            controller.view = appearancePopoverContent()
            popover.contentViewController = controller
            appearancePopover = popover
        }
        if popover.isShown {
            popover.close()
        } else {
            syncAppearanceControls()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        }
    }

    private var activeFindContext: (textView: NSTextView, scrollView: NSScrollView) {
        if editorScrollView.isFindBarVisible && !editorScrollView.isHidden {
            return (editorTextView, editorScrollView)
        }
        if previewScrollView.isFindBarVisible && !previewScrollView.isHidden {
            return (previewTextView, previewScrollView)
        }
        if window?.firstResponder === previewTextView {
            return (previewTextView, previewScrollView)
        }
        if window?.firstResponder === editorTextView {
            return (editorTextView, editorScrollView)
        }
        switch settings.mode {
        case .reader:
            return (previewTextView, previewScrollView)
        case .editor, .split:
            return (editorTextView, editorScrollView)
        }
    }

    private func setupEditor() {
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = false
        editorScrollView.autohidesScrollers = true
        editorScrollView.borderType = .noBorder

        editorTextView.minSize = .zero
        editorTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editorTextView.isVerticallyResizable = true
        editorTextView.isHorizontallyResizable = false
        editorTextView.autoresizingMask = [.width]
        editorTextView.textContainer?.widthTracksTextView = true
        let isMarkdown = documentFormat == .markdown
        editorTextView.textContainerInset = isMarkdown ? NSSize(width: 16, height: 25) : NSSize(width: 22, height: 22)
        let sourceStyle = NSMutableParagraphStyle()
        sourceStyle.lineHeightMultiple = isMarkdown ? 1.3 : 1.2
        editorTextView.defaultParagraphStyle = sourceStyle
        editorTextView.allowsUndo = true
        editorTextView.isRichText = false
        editorTextView.isAutomaticQuoteSubstitutionEnabled = false
        editorTextView.isAutomaticDashSubstitutionEnabled = false
        editorTextView.isAutomaticTextReplacementEnabled = false
        editorTextView.usesFindBar = true
        editorTextView.isIncrementalSearchingEnabled = true
        editorTextView.delegate = self
        editorTextView.onFindAction = { [weak self] action in
            self?.noteFindAction(action)
        }

        editorScrollView.documentView = editorTextView
        if isMarkdown {
            let ruler = MarkdownSourceRuler()
            ruler.textView = editorTextView
            contentHost.addSubview(ruler)
            sourceRuler = ruler
        }
    }

    private func setupPreview() {
        previewScrollView.hasVerticalScroller = true
        previewScrollView.hasHorizontalScroller = false
        previewScrollView.autohidesScrollers = true
        previewScrollView.borderType = .noBorder
        if documentFormat == .markdown {
            previewTextView.textContainer?.replaceLayoutManager(MarkdownLayoutManager())
            previewTextView.textContainer?.lineFragmentPadding = 0
        }

        previewTextView.minSize = .zero
        previewTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        previewTextView.isVerticallyResizable = true
        previewTextView.isHorizontallyResizable = false
        previewTextView.autoresizingMask = [.width]
        previewTextView.textContainer?.widthTracksTextView = false
        previewTextView.textContainer?.heightTracksTextView = false
        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.allowsUndo = false
        previewTextView.usesFindBar = true
        previewTextView.isIncrementalSearchingEnabled = true
        previewTextView.delegate = self
        previewTextView.onFindAction = { [weak self] action in
            self?.noteFindAction(action)
        }
        previewTextView.onMouseSelection = { [weak self] in
            guard let self, self.highlighterMode else { return }
            self.highlightPreviewSelection()
        }
        previewTextView.onTaskClick = { [weak self] sourceLocation in
            self?.toggleTask(atSourceLocation: sourceLocation) ?? false
        }

        previewTextView.onCommentClick = { [weak self] id in
            self?.setCommentsVisible(true)
            self?.commentsPanel?.reveal(id)
        }
        previewScrollView.documentView = previewTextView
    }

    private func setupFindOverview() {
        findMarkerView.isHidden = true
        findMarkerView.setAccessibilityLabel("Find result positions")

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(findControlTextChanged(_:)),
            name: NSControl.textDidChangeNotification,
            object: nil
        )

    }

    private func wireFindNavigationControls() {
        if let findBarView = editorScrollView.findBarView {
            wireFindNavigationControls(in: findBarView)
        }
        if let findBarView = previewScrollView.findBarView {
            wireFindNavigationControls(in: findBarView)
        }
    }

    private func wireFindNavigationControls(in view: NSView) {
        if let control = view as? NSSegmentedControl, isFindNavigationControl(control) {
            let id = ObjectIdentifier(control)
            if findNavigationTargets[id] == nil {
                findNavigationTargets[id] = FindNavigationTarget(target: control.target, action: control.action)
                control.target = self
                control.action = #selector(findNavigationSegmentClicked(_:))
            }
        }
        if let searchField = view as? NSSearchField {
            let id = ObjectIdentifier(searchField)
            if findSearchFieldTargets[id] == nil {
                findSearchFieldTargets[id] = FindNavigationTarget(target: searchField.target, action: searchField.action)
                searchField.target = self
                searchField.action = #selector(findSearchFieldSubmitted(_:))
            }
        }
        for subview in view.subviews {
            wireFindNavigationControls(in: subview)
        }
    }

    private func isFindNavigationControl(_ control: NSSegmentedControl) -> Bool {
        guard control.segmentCount == 2 else { return false }
        let tags = (0..<control.segmentCount).map { control.tag(forSegment: $0) }
        return tags.contains(NSTextFinder.Action.nextMatch.rawValue)
            && tags.contains(NSTextFinder.Action.previousMatch.rawValue)
    }

    @objc private func findNavigationSegmentClicked(_ sender: NSSegmentedControl) {
        let segment = clickedSegment(in: sender)
        let tag = segment >= 0 ? sender.tag(forSegment: segment) : sender.tag
        let action = NSTextFinder.Action(rawValue: tag)

        if let original = findNavigationTargets[ObjectIdentifier(sender)], let target = original.target, let selector = original.action {
            NSApp.sendAction(selector, to: target, from: sender)
        }

        if let action {
            noteFindAction(action)
        } else {
            scheduleFindOverviewUpdate()
        }
    }

    private func clickedSegment(in control: NSSegmentedControl) -> Int {
        if control.selectedSegment >= 0 {
            return control.selectedSegment
        }
        guard let window = control.window else { return -1 }
        let point = control.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        var x: CGFloat = 0
        for index in 0..<control.segmentCount {
            let segmentWidth = control.width(forSegment: index) > 0
                ? control.width(forSegment: index)
                : control.bounds.width / CGFloat(max(1, control.segmentCount))
            let nextX = x + segmentWidth
            if point.x >= x && point.x <= nextX {
                return index
            }
            x = nextX
        }
        return -1
    }

    @objc private func findSearchFieldSubmitted(_ sender: NSSearchField) {
        let previousQuery = trackedFindQuery
        if let original = findSearchFieldTargets[ObjectIdentifier(sender)], let target = original.target, let selector = original.action {
            NSApp.sendAction(selector, to: target, from: sender)
        }

        if previousQuery == sender.stringValue {
            noteFindAction(.nextMatch)
        } else {
            resetTrackedFindIndex()
            scheduleFindOverviewUpdate()
        }
    }

    private func noteFindAction(_ action: NSTextFinder.Action) {
        switch action {
        case .nextMatch:
            advanceTrackedFindIndex(by: 1)
        case .previousMatch:
            advanceTrackedFindIndex(by: -1)
        default:
            break
        }
        scheduleFindOverviewUpdate()
    }

    private func advanceTrackedFindIndex(by delta: Int) {
        let context = activeFindContext
        guard let query = currentFindQuery(for: context.scrollView), !query.isEmpty else { return }
        let matches = findMatches(for: query, in: context.textView)
        guard !matches.isEmpty else { return }

        let contextID = ObjectIdentifier(context.textView)
        let sameSearch = trackedFindContextID == contextID && trackedFindQuery == query
        let baseIndex: Int
        if sameSearch, let trackedFindIndex {
            baseIndex = trackedFindIndex
        } else {
            baseIndex = currentFindMatchIndex(in: matches, selection: context.textView.selectedRange()) ?? 0
        }

        trackedFindContextID = contextID
        trackedFindQuery = query
        trackedFindSelection = context.textView.selectedRange()
        trackedFindIndex = (baseIndex + delta + matches.count) % matches.count
    }

    @objc private func findControlTextChanged(_ notification: Notification) {
        guard let view = notification.object as? NSView, view.window === window else { return }
        guard isFindBarSubview(view) else { return }
        resetTrackedFindIndex()
        scheduleFindOverviewUpdate()
    }

    private func isFindBarSubview(_ view: NSView) -> Bool {
        if let findBarView = editorScrollView.findBarView, view.isDescendant(of: findBarView) {
            return true
        }
        if let findBarView = previewScrollView.findBarView, view.isDescendant(of: findBarView) {
            return true
        }
        return false
    }

    private func scheduleFindOverviewUpdate() {
        findUpdateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.updateFindOverview()
        }
        findUpdateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: item)
    }

    private func updateFindOverview() {
        wireFindNavigationControls()
        let context = activeFindContext
        let selection = context.textView.selectedRange()
        if !context.scrollView.isFindBarVisible && selection.length == 0 {
            hideFindOverview()
            return
        }
        guard !context.scrollView.isHidden, let query = currentFindQuery(for: context.scrollView), !query.isEmpty else {
            hideFindOverview()
            return
        }

        let matches = findMatches(for: query, in: context.textView)
        if !context.scrollView.isFindBarVisible && !selectionIntersectsFindMatch(selection, matches: matches) {
            hideFindOverview()
            return
        }
        let currentIndex = trackedOrSelectedFindIndex(
            matches: matches,
            selection: selection,
            query: query,
            textView: context.textView
        )
        if !context.scrollView.isFindBarVisible && currentIndex == nil {
            hideFindOverview()
            return
        }

        // Keep the native search field, navigation arrows and Done button unobstructed.
        findStatus = matches.isEmpty ? "No matches" : "Match \((currentIndex ?? 0) + 1) of \(matches.count)"
        updateSubtitle()

        if findCache?.fractions == nil {
            let fractions = markerFractions(for: matches, in: context.textView)
            findCache?.fractions = fractions
        }
        findMarkerView.markerFractions = findCache?.fractions ?? []
        findMarkerView.currentIndex = currentIndex
        positionFindMarkerView(for: context.scrollView)
        findMarkerView.isHidden = matches.isEmpty
    }

    private func resetTrackedFindIndex() {
        trackedFindContextID = nil
        trackedFindQuery = nil
        trackedFindSelection = NSRange(location: NSNotFound, length: 0)
        trackedFindIndex = nil
    }

    private func hideFindOverview() {
        findStatus = nil
        updateSubtitle()
        findMarkerView.isHidden = true
    }

    private func currentFindQuery(for scrollView: NSScrollView) -> String? {
        if scrollView.isFindBarVisible, let findBarView = scrollView.findBarView {
            if let searchField = firstSearchField(in: findBarView) {
                return searchField.stringValue
            }
            if let textField = firstTextField(in: findBarView) {
                return textField.stringValue
            }
            return nil
        }
        return NSPasteboard(name: .find).string(forType: .string)
    }

    private func firstSearchField(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField {
            return field
        }
        for subview in view.subviews {
            if let field = firstSearchField(in: subview) {
                return field
            }
        }
        return nil
    }

    private func firstTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField {
            return field
        }
        for subview in view.subviews {
            if let field = firstTextField(in: subview) {
                return field
            }
        }
        return nil
    }

    private func findMatches(for query: String, in view: NSTextView) -> [NSRange] {
        let id = ObjectIdentifier(view)
        if let cache = findCache, cache.view == id, cache.query == query { return cache.matches }
        let text = view.string as NSString
        guard !query.isEmpty, text.length > 0 else { return [] }
        var matches: [NSRange] = []
        var searchLocation = 0
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

        while searchLocation < text.length {
            let range = NSRange(location: searchLocation, length: text.length - searchLocation)
            let match = text.range(of: query, options: options, range: range)
            guard match.location != NSNotFound, match.length > 0 else { break }
            matches.append(match)
            searchLocation = match.location + match.length
        }
        findCache = (id, query, matches, nil)
        return matches
    }

    private func currentFindMatchIndex(in matches: [NSRange], selection: NSRange) -> Int? {
        guard !matches.isEmpty else { return nil }
        if let exact = matches.firstIndex(where: { NSEqualRanges($0, selection) }) {
            return exact
        }
        if selection.length > 0, let overlapping = matches.firstIndex(where: { NSIntersectionRange($0, selection).length > 0 }) {
            return overlapping
        }
        if let next = matches.firstIndex(where: { $0.location >= selection.location }) {
            return next
        }
        return matches.count - 1
    }

    private func trackedOrSelectedFindIndex(matches: [NSRange], selection: NSRange, query: String, textView: NSTextView) -> Int? {
        guard !matches.isEmpty else { return nil }

        let contextID = ObjectIdentifier(textView)
        let sameSearch = trackedFindContextID == contextID && trackedFindQuery == query
        let selectedIndex = currentFindMatchIndex(in: matches, selection: selection)

        if !sameSearch {
            trackedFindContextID = contextID
            trackedFindQuery = query
            trackedFindSelection = selection
            trackedFindIndex = selectedIndex ?? 0
            return trackedFindIndex
        }

        if !NSEqualRanges(selection, trackedFindSelection), let selectedIndex {
            trackedFindSelection = selection
            trackedFindIndex = selectedIndex
            return selectedIndex
        }

        if let trackedFindIndex {
            let clamped = min(max(0, trackedFindIndex), matches.count - 1)
            self.trackedFindIndex = clamped
            return clamped
        }

        trackedFindSelection = selection
        trackedFindIndex = selectedIndex ?? 0
        return trackedFindIndex
    }

    private func selectionIntersectsFindMatch(_ selection: NSRange, matches: [NSRange]) -> Bool {
        guard selection.length > 0 else { return false }
        return matches.contains { NSEqualRanges($0, selection) || NSIntersectionRange($0, selection).length > 0 }
    }

    private func markerFractions(for matches: [NSRange], in textView: NSTextView) -> [CGFloat] {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return [] }
        // Avoid forcing layout of the entire document for very common queries.
        if matches.count > 2000 {
            let length = CGFloat(max(1, textView.textStorage?.length ?? 0))
            return matches.map { CGFloat($0.location) / length }
        }
        layoutManager.ensureLayout(for: container)
        let usedRect = layoutManager.usedRect(for: container)
        let documentHeight = max(1, textView.bounds.height, usedRect.maxY + textView.textContainerInset.height * 2)

        return matches.map { match in
            let glyphRange = layoutManager.glyphRange(forCharacterRange: match, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
            let centerY = rect.midY + textView.textContainerInset.height
            let topBasedY = textView.isFlipped ? centerY : documentHeight - centerY
            return min(1, max(0, topBasedY / documentHeight))
        }
    }

    private func positionFindMarkerView(for scrollView: NSScrollView) {
        let scrollRect = scrollView.convert(scrollView.bounds, to: contentHost)
        let width: CGFloat = 8
        findMarkerView.frame = NSRect(
            x: scrollRect.maxX - width - 3,
            y: scrollRect.minY + 8,
            width: width,
            height: max(0, scrollRect.height - 16)
        ).integral
    }

    private func applyDocumentText(_ text: String) {
        isApplyingDocumentText = true
        editorTextView.string = text
        if let style = editorTextView.defaultParagraphStyle, let storage = editorTextView.textStorage {
            storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
        }
        isApplyingDocumentText = false
        sourceNeedsStyling = true
    }

    /// Applies text that changed on disk: keeps the reading position (or follows
    /// the bottom, tail-style), and briefly flashes the blocks that changed.
    func applyExternalUpdate(_ text: String) {
        let oldSource = editorTextView.string as NSString
        var oldBlockTextCounts: [String: Int] = [:]
        for block in blocks where NSMaxRange(block.sourceRange) <= oldSource.length {
            let blockText = oldSource.substring(with: block.sourceRange)
            oldBlockTextCounts[blockText, default: 0] += 1
        }

        let editorOrigin = editorScrollView.contentView.bounds.origin
        let editorSelection = editorTextView.selectedRange()

        let previewClip = previewScrollView.contentView
        let previewOrigin = previewClip.bounds.origin
        let documentHeight = previewScrollView.documentView?.frame.height ?? 0
        let wasAtBottom = previewClip.bounds.maxY >= documentHeight - 60

        applyDocumentText(text)
        let newLength = (text as NSString).length
        editorTextView.setSelectedRange(NSRange(location: min(editorSelection.location, newLength), length: 0))
        editorScrollView.contentView.scroll(to: editorOrigin)
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)

        renderWorkItem?.cancel()
        renderPreview()

        if let layoutManager = previewTextView.layoutManager, let container = previewTextView.textContainer {
            layoutManager.ensureLayout(for: container)
        }
        if wasAtBottom {
            let newHeight = previewScrollView.documentView?.frame.height ?? 0
            previewClip.scroll(to: NSPoint(x: 0, y: max(0, newHeight - previewClip.bounds.height)))
        } else {
            let newHeight = previewScrollView.documentView?.frame.height ?? 0
            let maxY = max(0, newHeight - previewClip.bounds.height)
            previewClip.scroll(to: NSPoint(x: previewOrigin.x, y: min(previewOrigin.y, maxY)))
        }
        previewScrollView.reflectScrolledClipView(previewClip)

        flashChangedBlocks(previousBlockTextCounts: oldBlockTextCounts)
        scheduleFindOverviewUpdate()
    }

    private func flashChangedBlocks(previousBlockTextCounts: [String: Int]) {
        guard let layoutManager = previewTextView.layoutManager else { return }
        let source = editorTextView.string as NSString
        let flashColor = palette.link.withAlphaComponent(0.16)
        var flashed = false
        var remainingBlockTextCounts = previousBlockTextCounts
        for block in blocks {
            guard NSMaxRange(block.sourceRange) <= source.length else { continue }
            let blockText = source.substring(with: block.sourceRange)
            if let count = remainingBlockTextCounts[blockText], count > 0 {
                remainingBlockTextCounts[blockText] = count - 1
                continue
            }
            layoutManager.addTemporaryAttribute(.backgroundColor, value: flashColor, forCharacterRange: block.previewRange)
            flashed = true
        }
        guard flashed else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let view = self?.previewTextView, let storage = view.textStorage else { return }
            view.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        }
    }

    private func applySettings(renderImmediately: Bool) {
        if !renderImmediately && settings.mode != .editor && pendingReadingLocation == nil {
            pendingReadingLocation = topLocation(in: previewTextView)
        }
        if !renderImmediately { settings.save() }

        // System controls (segmented controls, labels, scrollers) draw for the
        // window's appearance, not our palette — keep the two in sync or light
        // themes on a dark system render white-on-white.
        switch settings.theme {
        case .system:
            window?.appearance = nil
        case .light, .sepia:
            window?.appearance = NSAppearance(named: .aqua)
        case .dark:
            window?.appearance = NSAppearance(named: .darkAqua)
        }

        let palette = ReaderPalette.palette(for: settings.theme)
        self.palette = palette
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = palette.background.cgColor
        contentHost.palette = palette
        editorTextView.backgroundColor = palette.background
        editorTextView.textColor = palette.foreground
        editorTextView.insertionPointColor = palette.foreground
        let editorSize = documentFormat == .markdown ? max(12, settings.fontSize * 0.88) : max(12, settings.fontSize - 1)
        editorTextView.font = .monospacedSystemFont(ofSize: editorSize, weight: .regular)
        sourceRuler?.palette = palette
        sourceNeedsStyling = true

        previewTextView.backgroundColor = palette.background
        previewTextView.linkTextAttributes = [.foregroundColor: palette.link, .underlineStyle: NSUnderlineStyle.single.rawValue]

        editorScrollView.backgroundColor = palette.background
        previewScrollView.backgroundColor = palette.background

        updateEmptyState()
        refreshLayout()
        if emptyReader == nil {
            syncControls()
            renderImmediately ? renderPreview() : scheduleRender()
        }
    }

    private func syncControls() {
        if documentFormat == .markdown {
            for button in markdownModeButtons {
                button.state = button.tag == settings.mode.rawValue ? .on : .off
            }
        } else {
            viewModeGroup.selectedIndex = settings.mode.rawValue
        }
        highlighterButton.state = highlighterMode ? .on : .off
        penPopUp.selectItem(at: MarkerPen.pens.firstIndex { $0.name == settings.markerPenName } ?? 0)
        updateHighlighterPresentation()
        if appearancePopover?.isShown == true { syncAppearanceControls() }
    }

    private func syncAppearanceControls() {
        fontControl.selectedSegment = ReaderFont.allCases.firstIndex(of: settings.font) ?? 0
        fontSizeControl.selectedSegment = ReadingSettings.fontSizeOptions.firstIndex(of: settings.fontSize) ?? 2
        widthControl.selectedSegment = ReadingSettings.lineWidthOptions.firstIndex(where: { $0.width == settings.lineWidth }) ?? 1
        themeControl.selectedSegment = ReaderTheme.allCases.firstIndex(of: settings.theme) ?? 0
    }

    private func updatePreviewGeometry() {
        let viewportWidth = max(1, previewScrollView.contentView.bounds.width)
        let isMarkdown = documentFormat == .markdown
        let compact = viewportWidth < 500
        let margin: CGFloat = isMarkdown ? (compact ? 22 : 42) : (compact ? 16 : 32)
        let readableWidth = min(settings.lineWidth, max(120, viewportWidth - margin * 2))
        let horizontalInset = floor((viewportWidth - readableWidth) / 2)
        previewTextView.textContainer?.containerSize = NSSize(width: readableWidth, height: CGFloat.greatestFiniteMagnitude)
        previewTextView.textContainerInset = NSSize(width: horizontalInset, height: isMarkdown ? (compact ? 29 : 41) : 32)
    }

    private func refreshLayout() {
        let rootBounds = rootView.bounds
        guard rootBounds.width > 0, rootBounds.height > 0 else {
            DispatchQueue.main.async { [weak self] in
                self?.refreshLayout()
            }
            return
        }

        contentHost.frame = rootBounds

        var contentBounds = contentHost.bounds
        if showingComments, let panel = commentsPanel, emptyReader == nil {
            let width = min(330, max(276, floor(contentBounds.width * 0.3)))
            panel.frame = NSRect(x: contentBounds.maxX - width, y: 0, width: width, height: contentBounds.height)
            contentBounds.size.width -= width
        }
        commentsPanel?.isHidden = !showingComments || emptyReader != nil
        let hasRoom = !showingComments || contentBounds.width >= (settings.mode == .split ? 880 : 630)
        if hasRoom && settings.showOutline && documentFormat == .markdown && (settings.mode != .reader || !editorTextView.string.isEmpty) {
            let outline = self.outline ?? makeOutline()
            let outlineWidth = min(250, max(170, floor(contentBounds.width * 0.22)))
            outline.isHidden = false
            outlineDividerView.isHidden = false
            outline.frame = NSRect(x: contentBounds.minX, y: contentBounds.minY, width: outlineWidth, height: contentBounds.height)
            outlineDividerView.frame = NSRect(x: contentBounds.minX + outlineWidth, y: contentBounds.minY, width: 1, height: contentBounds.height)
            contentBounds = NSRect(x: contentBounds.minX + outlineWidth + 1, y: contentBounds.minY, width: contentBounds.width - outlineWidth - 1, height: contentBounds.height)
        } else {
            outline?.isHidden = true
            outlineDividerView.isHidden = true
        }
        switch settings.mode {
        case .reader:
            editorScrollView.isHidden = true
            dividerView.isHidden = true
            previewScrollView.isHidden = false
            previewScrollView.frame = contentBounds
        case .editor:
            editorScrollView.isHidden = false
            dividerView.isHidden = true
            previewScrollView.isHidden = true
            layoutSource(in: contentBounds)
        case .split:
            editorScrollView.isHidden = false
            dividerView.isHidden = false
            previewScrollView.isHidden = false
            let dividerWidth: CGFloat = 1
            let editorWidth = floor((contentBounds.width - dividerWidth) * 0.48)
            let previewWidth = contentBounds.width - editorWidth - dividerWidth
            layoutSource(in: NSRect(x: contentBounds.minX, y: contentBounds.minY, width: editorWidth, height: contentBounds.height))
            dividerView.frame = NSRect(x: contentBounds.minX + editorWidth, y: contentBounds.minY, width: dividerWidth, height: contentBounds.height)
            previewScrollView.frame = NSRect(x: contentBounds.minX + editorWidth + dividerWidth, y: contentBounds.minY, width: previewWidth, height: contentBounds.height)
        }

        contentHost.layoutSubtreeIfNeeded()
        updatePreviewGeometry()
        sourceRuler?.isHidden = editorScrollView.isHidden
        findCache?.fractions = nil
        if let renderedImageWidth, renderedImageWidth != imageWidth, !previewScrollView.isHidden {
            scheduleRender()
        }
        emptyReader?.frame = contentBounds
        previewTextView.updateCopyButtons()
        scheduleFindOverviewUpdate()
    }

    private func makeOutline() -> ReaderOutline {
        let outline = ReaderOutline()
        outline.onJump = { [weak self] heading in
            self?.scroll(to: heading)
            self?.focusActivePane()
        }
        contentHost.addSubview(outline, positioned: .below, relativeTo: outlineDividerView)
        outline.update(headings, palette: palette)
        self.outline = outline
        return outline
    }

    private func layoutSource(in bounds: NSRect) {
        let gutterWidth = sourceRuler?.preferredWidth ?? 0
        sourceRuler?.frame = NSRect(x: bounds.minX, y: bounds.minY, width: gutterWidth, height: bounds.height)
        sourceRuler?.needsDisplay = true
        editorScrollView.frame = NSRect(x: bounds.minX + gutterWidth, y: bounds.minY,
                                       width: max(0, bounds.width - gutterWidth), height: bounds.height)
    }

    private var imageWidth: CGFloat {
        guard let container = previewTextView.textContainer else { return settings.lineWidth }
        return max(120, container.containerSize.width - 2 * container.lineFragmentPadding)
    }

    private func scheduleRender() {
        renderWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.renderPreview()
        }
        renderWorkItem = item
        let delay = settings.mode == .editor ? 0.2 : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @objc private func mermaidDiagramDidRender(_ notification: Notification) {
        guard let source = notification.object as? String, pendingMermaidSources.contains(source) else { return }
        let clipView = previewScrollView.contentView
        let origin = clipView.bounds.origin
        renderPreview()
        let documentHeight = previewScrollView.documentView?.frame.height ?? 0
        clipView.scroll(to: NSPoint(x: origin.x, y: min(origin.y, max(0, documentHeight - clipView.bounds.height))))
        previewScrollView.reflectScrolledClipView(clipView)
    }

    private func renderPreview() {
        renderWorkItem?.cancel()
        renderWorkItem = nil
        findCache = nil
        updateSourcePresentation()
        let baseURL = markdownDocument?.fileURL?.deletingLastPathComponent()
        var renderSettings = settings
        renderSettings.lineWidth = imageWidth
        let selection = previewTextView.selectedRange()
        let result = DocumentRenderer.render(
            editorTextView.string,
            format: documentFormat,
            settings: renderSettings,
            baseURL: baseURL
        )
        let text = result.attributedString
        pendingMermaidSources = result.pendingMermaidSources
        previewTextView.hasFencedBlocks = result.hasFencedBlocks
        renderedImageWidth = documentFormat == .markdown && text.containsAttachments ? renderSettings.lineWidth : nil
        previewTextView.textStorage?.setAttributedString(text)
        previewTextView.setSelectedRange(NSIntersectionRange(selection, NSRange(location: 0, length: text.length)))
        updateComments(result.comments)
        headings = result.headings
        blocks = result.blocks
        outline?.update(headings, palette: palette)
        updateEmptyState()
        if let location = pendingReadingLocation, location > 0 {
            scrollTextView(previewTextView, in: previewScrollView, toCharacterLocation: location)
        }
        pendingReadingLocation = nil
        updateReadingPosition()
        updateStatistics(result)
        scheduleFindOverviewUpdate()
    }

    private func updateSourcePresentation() {
        guard sourceNeedsStyling, !editorScrollView.isHidden, let sourceRuler else { return }
        MarkdownSourceStyling.apply(to: editorTextView, palette: palette)
        let previousWidth = sourceRuler.preferredWidth
        sourceRuler.updateLineStarts(from: editorTextView.string as NSString)
        if sourceRuler.preferredWidth != previousWidth { refreshLayout() }
        sourceNeedsStyling = false
    }

    // MARK: - Markdown review

    private func updateComments(_ items: [LocatedComment]) {
        guard documentFormat == .markdown else { return }
        commentsPanel?.palette = palette
        guard !items.isEmpty || !comments.isEmpty else { return }
        comments = items
        let open = items.filter { $0.note.status == .open }
        commentsButton.title = open.isEmpty ? "" : "\(open.count)"
        commentsButton.imagePosition = open.isEmpty ? .imageOnly : .imageLeading
        commentsButton.contentTintColor = showingComments || !open.isEmpty ? palette.link : nil
        commentsButton.sizeToFit()
        commentsPanel?.update(items)
        guard !open.isEmpty, let storage = previewTextView.textStorage else { return }
        // Reader-only annotations. The renderer used by PDF and print stays clean.
        storage.beginEditing()
        for item in open {
            guard let range = item.previewRange else { continue }
            storage.addAttributes([.reviewID: item.note.id, .toolTip: item.note.text,
                                   .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                   .underlineColor: NSColor.systemOrange], range: range)
        }
        storage.endEditing()
    }

    private func setCommentsVisible(_ visible: Bool) {
        guard documentFormat == .markdown, emptyReader == nil, visible != showingComments else { return }
        if visible && commentsPanel == nil {
            let panel = CommentsPanel()
            panel.palette = palette
            panel.onClose = { [weak self] in self?.setCommentsVisible(false) }
            panel.onNew = { [weak self] in self?.addComment(nil) }
            panel.onSave = { [weak self] original, note in self?.saveComment(original, note) ?? false }
            panel.onJump = { [weak self] item in
                guard let self, let range = item.previewRange, NSMaxRange(range) <= (self.previewTextView.textStorage?.length ?? 0) else { return }
                if self.settings.mode == .editor { self.setMode(.reader) }
                self.previewTextView.scrollRangeToVisible(range)
                self.previewTextView.showFindIndicator(for: range)
            }
            panel.onCopy = { [weak self] in self?.copyReview() }
            commentsPanel = panel
            contentHost.addSubview(panel)
            panel.update(comments)
            updateCommentSaveStatus()
        }
        let location = topLocation(in: previewTextView)
        showingComments = visible
        commentsButton.contentTintColor = visible || comments.contains { $0.note.status == .open } ? palette.link : nil
        refreshLayout()
        if settings.mode != .editor && location > 0 {
            scrollTextView(previewTextView, in: previewScrollView, toCharacterLocation: location)
        }
        if !visible { focusActivePane() }
    }

    @objc private func commentsClicked() {
        if settings.mode != .editor && previewTextView.selectedRange().length > 0 {
            addComment(nil)
        } else {
            toggleComments(nil)
        }
    }

    @objc func toggleComments(_ sender: Any?) { setCommentsVisible(!showingComments) }

    @objc func addComment(_ sender: Any?) {
        guard documentFormat == .markdown, emptyReader == nil else { NSSound.beep(); return }
        if renderWorkItem != nil { renderPreview() }
        let range = settings.mode == .editor ? NSRange(location: 0, length: 0) : previewTextView.selectedRange()
        let note = ReviewComment.draft(selection: range, preview: previewTextView.string as NSString,
                                       source: editorTextView.string as NSString, blocks: blocks, headings: headings)
        setCommentsVisible(true)
        if range.length > 0 { previewTextView.scrollRangeToVisible(range) }
        commentsPanel?.compose(note)
    }

    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        if textView === previewTextView && documentFormat == .markdown && emptyReader == nil {
            let item = NSMenuItem(title: "Add Comment…", action: #selector(addComment(_:)), keyEquivalent: "M")
            item.keyEquivalentModifierMask = [.command, .shift]
            item.target = self
            menu.insertItem(.separator(), at: 0)
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    func updateCommentSaveStatus() {
        guard let panel = commentsPanel, let document = markdownDocument else { return }
        panel.needsFileSave = document.fileURL == nil || document.isDocumentEdited
    }

    private func saveComment(_ original: ReviewComment?, _ updated: ReviewComment?) -> Bool {
        guard let document = markdownDocument, documentFormat == .markdown else { return false }
        do {
            // Catch writes during the file watcher's debounce window before computing offsets.
            let autosave = document.fileURL != nil && !document.isDocumentEdited
            if autosave { try document.reloadFromDiskIfChanged() }
            let (range, markup) = try ReviewFile.edit(in: editorTextView.string as NSString, original: original, updated: updated)
            let selection = editorTextView.selectedRange()
            guard replaceEditorText(in: range, with: markup) else { return false }
            if NSMaxRange(selection) <= range.location { editorTextView.setSelectedRange(selection) }
            previewTextView.setSelectedRange(NSRange(location: 0, length: 0))
            renderPreview()
            if autosave { document.save(nil) }
            return true
        } catch {
            if let window { NSAlert(error: error).beginSheetModal(for: window) }
            return false
        }
    }

    private func copyReview() {
        if renderWorkItem != nil { renderPreview() }
        let path = markdownDocument?.fileURL?.path ?? "Untitled (unsaved)"
        let text = ReviewFile.handoff(path: path, comments: comments)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func updateEmptyState() {
        let show = settings.mode == .reader && editorTextView.string.isEmpty && markdownDocument?.fileURL == nil
        if show && emptyReader == nil {
            let placeholder = EmptyReaderView(target: self)
            emptyReader = placeholder
            contentHost.addSubview(placeholder)
            window?.toolbar?.isVisible = false
            if markdownDocument?.fileURL == nil { window?.titleVisibility = .hidden }
            refreshLayout()
        } else if !show {
            installToolbarIfNeeded()
            if let emptyReader {
                emptyReader.removeFromSuperview()
                self.emptyReader = nil
                window?.toolbar?.isVisible = true
                window?.titleVisibility = .visible
                refreshLayout()
            }
        }
    }

    private func updateReadingPosition() {
        previewTextView.updateCopyButtons()
        if let outline, !outline.isHidden {
            let editing = settings.mode == .editor
            outline.track(location: topLocation(in: editing ? editorTextView : previewTextView), inSource: editing)
        }
    }

    private func updateStatistics(_ result: DocumentRenderResult) {
        var text = editorTextView.string
        if !comments.isEmpty {
            let body = NSMutableString(string: text)
            for item in comments.reversed() { body.deleteCharacters(in: item.sourceRange) }
            text = body as String
        }
        let words = wordCount(in: text)
        let tokens = max(1, text.utf8.count / 4)

        var parts: [String] = []
        if let recordsCount = result.recordsCount {
            parts.append("\(recordsCount) \(recordsCount == 1 ? "record" : "records")")
        } else if result.tasksTotal > 0 {
            parts.append("\(result.tasksCompleted)/\(result.tasksTotal) tasks")
        }
        parts.append(words == 1 ? "1 word" : "\(formatCount(words)) words")
        parts.append("~\(formatCount(tokens)) tokens")
        subtitle = text.isEmpty ? "" : parts.joined(separator: "  ·  ")
        updateSubtitle()
    }

    private func wordCount(in text: String) -> Int {
        var words = 0
        var inWord = false
        // Most Markdown and JSON uses ASCII whitespace. Preserve Unicode word
        // boundaries by switching to scalars at the first non-ASCII byte.
        let bytes = text.utf8
        var index = bytes.startIndex
        while index < bytes.endIndex {
            let byte = bytes[index]
            if byte >= 128 { break }
            let space = byte == 32 || (9...13).contains(byte)
            if !space && !inWord { words += 1 }
            inWord = !space
            bytes.formIndex(after: &index)
        }
        let scalars = text.unicodeScalars
        while index < scalars.endIndex {
            let space = scalars[index].properties.isWhitespace
            if !space && !inWord { words += 1 }
            inWord = !space
            scalars.formIndex(after: &index)
        }
        return words
    }

    private func updateSubtitle() {
        let value = findStatus ?? (settings.showStats ? subtitle : "")
        if window?.subtitle != value { window?.subtitle = value }
    }

    private func formatCount(_ value: Int) -> String {
        value >= 10_000 ? String(format: "%.1fk", Double(value) / 1000) : "\(value)"
    }

    func toggleStats() {
        settings.showStats.toggle()
        settings.save()
        updateSubtitle()
    }

    // Toggles the [ ]/[x] state of the task whose line starts at the given
    // source offset, and autosaves so external tools see the change immediately.
    private func toggleTask(atSourceLocation location: Int) -> Bool {
        let source = editorTextView.string as NSString
        guard source.length > 0, location < source.length else { return false }

        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        source.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        let lineRange = NSRange(location: lineStart, length: contentsEnd - lineStart)
        let line = source.substring(with: lineRange) as NSString

        let boxRange = line.range(of: #"\[[ xX]\]"#, options: .regularExpression)
        guard boxRange.location != NSNotFound else { return false }
        let replacement = line.substring(with: boxRange) == "[ ]" ? "[x]" : "[ ]"

        let wasClean = !(markdownDocument?.isDocumentEdited ?? true)
        replaceEditorText(in: NSRange(location: lineStart + boxRange.location, length: boxRange.length), with: replacement)
        if wasClean, markdownDocument?.fileURL != nil {
            markdownDocument?.save(nil)
        }
        return true
    }

    func toggleOutline() {
        guard documentFormat == .markdown else { return }
        let location = topLocation(in: previewTextView)
        settings.showOutline.toggle()
        settings.save()
        refreshLayout()
        if settings.mode != .editor && location > 0 {
            scrollTextView(previewTextView, in: previewScrollView, toCharacterLocation: location)
        }
        updateReadingPosition()
    }

    func toggleHighlighterMode() {
        guard documentFormat == .markdown else {
            NSSound.beep()
            return
        }
        highlighterMode.toggle()
        syncControls()
    }

    @objc func highlightSelection(_ sender: Any?) {
        guard documentFormat == .markdown else {
            NSSound.beep()
            return
        }
        if window?.firstResponder === editorTextView, editorTextView.selectedRange().length > 0 {
            let source = editorTextView.string as NSString
            let selection = trimmedRange(editorTextView.selectedRange(), in: source)
            let segments = paragraphSegments(in: selection, of: source)
                .map { extendOverInlineMarkup(trimmedRange($0, in: source), in: source) }
                .filter { $0.length > 0 }
            guard !segments.isEmpty else {
                NSSound.beep()
                return
            }
            applyHighlightToggle(to: segments)
            return
        }
        highlightPreviewSelection()
    }

    // Maps the preview selection to markdown source ranges block by block, so
    // selections spanning styled text, joined lines, or multiple paragraphs all
    // work. Each overlapped block becomes its own highlight segment (inline ==
    // markers cannot cross block boundaries).
    private func highlightPreviewSelection() {
        let previewText = previewTextView.string as NSString
        let selection = trimmedRange(previewTextView.selectedRange(), in: previewText)
        guard selection.length > 0 else {
            NSSound.beep()
            return
        }

        let source = editorTextView.string as NSString
        var segments: [NSRange] = []
        for block in blocks where block.supportsHighlight {
            let overlap = NSIntersectionRange(block.previewRange, selection)
            guard overlap.length > 0 else { continue }
            guard NSMaxRange(block.previewRange) <= previewText.length, NSMaxRange(block.sourceRange) <= source.length else { continue }

            let renderedBlock = previewText.substring(with: block.previewRange)
            let sourceBlock = source.substring(with: block.sourceRange)
            guard let mapped = MarkdownRenderer.mapRenderedRangeToSource(
                rendered: renderedBlock,
                source: sourceBlock,
                start: overlap.location - block.previewRange.location,
                end: overlap.location - block.previewRange.location + overlap.length
            ) else { continue }

            var segment = NSRange(location: block.sourceRange.location + mapped.start, length: mapped.end - mapped.start)
            segment = extendOverInlineMarkup(trimmedRange(segment, in: source), in: source)
            if segment.length > 0 {
                segments.append(segment)
            }
        }
        guard !segments.isEmpty else {
            NSSound.beep()
            return
        }
        applyHighlightToggle(to: segments)
    }

    private func applyHighlightToggle(to segments: [NSRange]) {
        for segment in segments.sorted(by: { $0.location > $1.location }) {
            toggleHighlight(around: segment)
        }
    }

    private func toggleHighlight(around range: NSRange) {
        let source = editorTextView.string as NSString
        let text = source.substring(with: range)

        if range.location >= 2, NSMaxRange(range) + 2 <= source.length,
           source.substring(with: NSRange(location: range.location - 2, length: 2)) == "==",
           source.substring(with: NSRange(location: NSMaxRange(range), length: 2)) == "==" {
            replaceEditorText(in: NSRange(location: range.location - 2, length: range.length + 4), with: text)
            return
        }

        let closeTag = "</mark>"
        if source.length >= NSMaxRange(range) + closeTag.count,
           source.substring(with: NSRange(location: NSMaxRange(range), length: closeTag.count)) == closeTag,
           let openTag = markOpenTagRange(endingAt: range.location, in: source) {
            let full = NSRange(location: openTag.location, length: NSMaxRange(range) + closeTag.count - openTag.location)
            replaceEditorText(in: full, with: text)
            return
        }

        let pen = MarkerPen.pen(named: settings.markerPenName)
        let wrapped = pen.isDefault
            ? "==\(text)=="
            : "<mark style=\"background:\(pen.hexString)\">\(text)</mark>"
        replaceEditorText(in: range, with: wrapped)
    }

    private func markOpenTagRange(endingAt location: Int, in source: NSString) -> NSRange? {
        guard location > 0, source.character(at: location - 1) == UInt16(UInt8(ascii: ">")) else { return nil }
        let openStart = source.range(of: "<mark", options: .backwards, range: NSRange(location: 0, length: location))
        guard openStart.location != NSNotFound else { return nil }
        let tag = source.substring(with: NSRange(location: openStart.location, length: location - openStart.location))
        // The tag must be a single <mark ...> with no other angle brackets inside.
        guard !tag.dropFirst().dropLast().contains(">"), !tag.dropFirst().contains("<") else { return nil }
        return NSRange(location: openStart.location, length: location - openStart.location)
    }

    // Extends a source range outward over inline markup characters so a wrap
    // never splits a delimiter pair (e.g. selecting "Goal:" inside "**Goal:**").
    private func extendOverInlineMarkup(_ range: NSRange, in source: NSString) -> NSRange {
        let markup = Set("*_~`".utf16)
        var start = range.location
        var end = NSMaxRange(range)
        while start > 0, markup.contains(source.character(at: start - 1)) {
            start -= 1
        }
        while end < source.length, markup.contains(source.character(at: end)) {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    // Splits an editor selection into highlightable segments: blank lines break
    // segments, and list/quote/heading lines become per-line segments starting
    // after their block prefix.
    private func paragraphSegments(in range: NSRange, of text: NSString) -> [NSRange] {
        guard range.length > 0 else { return [] }
        var segments: [NSRange] = []
        var currentStart: Int?
        var currentEnd = 0
        let selectionEnd = NSMaxRange(range)
        var location = range.location

        func flush() {
            if let start = currentStart, currentEnd > start {
                segments.append(NSRange(location: start, length: currentEnd - start))
            }
            currentStart = nil
        }

        while location < selectionEnd {
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0
            text.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))

            let lineText = text.substring(with: NSRange(location: lineStart, length: contentsEnd - lineStart))
            let trimmedLine = lineText.trimmingCharacters(in: .whitespaces)
            let segmentStart = max(lineStart, range.location)
            let segmentEnd = min(contentsEnd, selectionEnd)

            if trimmedLine.isEmpty {
                flush()
            } else if let prefixLength = blockPrefixLength(of: lineText) {
                flush()
                let start = max(segmentStart, lineStart + prefixLength)
                if segmentEnd > start {
                    segments.append(NSRange(location: start, length: segmentEnd - start))
                }
            } else {
                if currentStart == nil {
                    currentStart = segmentStart
                }
                currentEnd = segmentEnd
            }

            guard lineEnd > location else { break }
            location = lineEnd
        }
        flush()
        return segments
    }

    // Length of a leading list/quote/heading marker (in UTF-16 units), or nil
    // for a plain paragraph line.
    private func blockPrefixLength(of line: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "^\\s*(?:[-*+]\\s+(?:\\[[ xX]\\]\\s+)?|\\d+[.)]\\s+|>\\s*|#{1,6}\\s+)"),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              match.range.length > 0 else {
            return nil
        }
        return match.range.length
    }

    @discardableResult
    private func replaceEditorText(in range: NSRange, with replacement: String) -> Bool {
        guard editorTextView.shouldChangeText(in: range, replacementString: replacement) else { return false }
        editorTextView.textStorage?.replaceCharacters(in: range, with: replacement)
        editorTextView.didChangeText()
        return true
    }

    private func trimmedRange(_ range: NSRange, in text: NSString) -> NSRange {
        let whitespace = CharacterSet.whitespacesAndNewlines
        var start = range.location
        var end = range.location + range.length
        guard start >= 0, end <= text.length else { return NSRange(location: 0, length: 0) }
        while start < end, let scalar = Unicode.Scalar(text.character(at: start)), whitespace.contains(scalar) {
            start += 1
        }
        while end > start, let scalar = Unicode.Scalar(text.character(at: end - 1)), whitespace.contains(scalar) {
            end -= 1
        }
        return NSRange(location: start, length: end - start)
    }

    // Jumps to the first heading whose title matches (case-insensitive, prefix
    // or substring). Retries briefly because the initial render is async.
    func jumpToHeading(named name: String, attempt: Int = 0) {
        let query = name.lowercased()
        let match = headings.first { $0.title.lowercased() == query }
            ?? headings.first { $0.anchor == query }
            ?? headings.first { $0.title.lowercased().hasPrefix(query) }
            ?? headings.first { $0.title.lowercased().contains(query) }
        if let match {
            scroll(to: match)
            return
        }
        guard attempt < 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.jumpToHeading(named: name, attempt: attempt + 1)
        }
    }

    private func scroll(to heading: OutlineHeading) {
        if settings.mode != .editor {
            scrollTextView(previewTextView, in: previewScrollView, toCharacterLocation: heading.previewRange.location)
        }
        if settings.mode != .reader {
            let location = min(heading.sourceLocation, (editorTextView.string as NSString).length)
            editorTextView.setSelectedRange(NSRange(location: location, length: 0))
            scrollTextView(editorTextView, in: editorScrollView, toCharacterLocation: location)
        }
        // A short final section may not scroll all the way to the top.
        if let outline, !outline.isHidden { outline.track(location: heading.previewRange.location, inSource: false) }
    }

    private func scrollTextView(_ textView: NSTextView, in scrollView: NSScrollView, toCharacterLocation location: Int) {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let length = (textView.string as NSString).length
        guard length > 0 else { return }
        let safeLocation = max(0, min(location, length - 1))
        let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: safeLocation, length: 1), actualCharacterRange: nil)
        layoutManager.ensureLayout(forGlyphRange: glyphRange)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
        rect.origin.y += textView.textContainerInset.height
        let target = NSPoint(x: 0, y: location == 0 ? 0 : max(0, rect.minY - 14))
        scrollView.contentView.scroll(to: target)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func setMode(_ mode: ReadingMode) {
        guard mode != settings.mode else { return }
        if renderWorkItem != nil { renderPreview() }
        let fromSource = settings.mode == .editor || (settings.mode == .split && window?.firstResponder === editorTextView)
        let location = topLocation(in: fromSource ? editorTextView : previewTextView)
        let anchor = blocks.first {
            NSMaxRange(fromSource ? $0.sourceRange : $0.previewRange) >= location
        } ?? blocks.last
        settings.mode = mode
        settings.save()
        updateEmptyState()
        if emptyReader == nil { syncControls() }
        refreshLayout()
        updateSourcePresentation()
        if mode != .editor {
            let target = fromSource ? anchor?.previewRange.location ?? 0 : location
            scrollTextView(previewTextView, in: previewScrollView, toCharacterLocation: target)
        }
        if mode != .reader {
            let target = fromSource ? location : anchor?.sourceRange.location ?? 0
            if !fromSource && editorTextView.selectedRange().length == 0 {
                editorTextView.setSelectedRange(NSRange(location: target, length: 0))
            }
            scrollTextView(editorTextView, in: editorScrollView, toCharacterLocation: target)
        }
        focusActivePane()
        updateReadingPosition()
    }

    func stepTextSize(by delta: Int) {
        let sizes = ReadingSettings.fontSizeOptions
        let next = (sizes.firstIndex(of: settings.fontSize) ?? 2) + delta
        if sizes.indices.contains(next) { setReaderFontSize(sizes[next]) }
    }

    private func focusActivePane() {
        switch settings.mode {
        case .reader:
            window?.makeFirstResponder(previewTextView)
        case .editor, .split:
            window?.makeFirstResponder(editorTextView)
        }
    }

    @objc private func fontChanged(_ sender: NSSegmentedControl) {
        setReaderFont(ReaderFont.allCases[sender.selectedSegment])
    }

    @objc private func fontSizeChanged(_ sender: NSSegmentedControl) {
        setReaderFontSize(ReadingSettings.fontSizeOptions[sender.selectedSegment])
    }

    @objc private func widthChanged(_ sender: NSSegmentedControl) {
        setReaderLineWidth(ReadingSettings.lineWidthOptions[sender.selectedSegment].width)
    }

    @objc private func themeChanged(_ sender: NSSegmentedControl) {
        setReaderTheme(ReaderTheme.allCases[sender.selectedSegment])
    }

    private func segmented(_ labels: [String], action: Selector) -> NSSegmentedControl {
        let control = ClickThroughSegmentedControl(labels: labels, trackingMode: .selectOne, target: self, action: action)
        control.segmentStyle = .rounded
        control.controlSize = .regular
        control.font = .systemFont(ofSize: 12, weight: .semibold)
        control.isEnabled = true
        for index in 0..<control.segmentCount {
            control.setEnabled(true, forSegment: index)
        }
        return control
    }

    private func label(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: 12, weight: .medium)
        field.textColor = .secondaryLabelColor
        return field
    }

}

extension NSToolbarItem.Identifier {
    static let outline = NSToolbarItem.Identifier("outline")
    static let viewMode = NSToolbarItem.Identifier("viewMode")
    static let highlighter = NSToolbarItem.Identifier("highlighter")
    static let comments = NSToolbarItem.Identifier("comments")
    static let find = NSToolbarItem.Identifier("find")
    static let appearance = NSToolbarItem.Identifier("appearance")
}

private final class MarkdownRootView: NSView {}

private final class FindScrollView: NSScrollView {
    var onFindBarChange: (() -> Void)?
    override var isFindBarVisible: Bool {
        didSet { onFindBarChange?() }
    }
}

private final class PaneHostView: NSView {
    weak var editorView: NSView?
    weak var previewView: NSView?
    weak var dividerView: NSView?

    var palette = ReaderPalette.palette(for: .system) {
        didSet { needsDisplay = true }
    }
}

private final class SeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        dirtyRect.fill()
    }
}

private final class ClickThroughSegmentedControl: NSSegmentedControl {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

private final class ViewModeButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        if state == .on {
            NSColor.labelColor.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct FindNavigationTarget {
    let target: AnyObject?
    let action: Selector?
}

private final class FindOverviewMarkerView: NSView {
    var markerFractions: [CGFloat] = [] {
        didSet { needsDisplay = true }
    }

    var currentIndex: Int? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !markerFractions.isEmpty else { return }

        NSColor.separatorColor.withAlphaComponent(0.45).setFill()
        NSBezierPath(rect: NSRect(x: floor(bounds.midX), y: 0, width: 1, height: bounds.height)).fill()

        let markerHeight: CGFloat = 4
        var lastY: CGFloat = -markerHeight
        NSColor.systemYellow.setFill()
        for fraction in markerFractions {
            let y = min(max(fraction * bounds.height - markerHeight / 2, 0), max(0, bounds.height - markerHeight))
            guard y - lastY >= 1 else { continue }
            lastY = y
            let rect = NSRect(x: 1, y: y, width: max(2, bounds.width - 2), height: markerHeight)
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }
        if let currentIndex, markerFractions.indices.contains(currentIndex) {
            let y = min(max(markerFractions[currentIndex] * bounds.height - markerHeight / 2, 0), max(0, bounds.height - markerHeight))
            let rect = NSRect(x: 1, y: y, width: max(2, bounds.width - 2), height: markerHeight)
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            NSColor.systemOrange.setFill()
            path.fill()
        }
    }
}

class FindTrackingTextView: NSTextView {
    var onFindAction: ((NSTextFinder.Action) -> Void)?

    override func performTextFinderAction(_ sender: Any?) {
        let tag: Int
        if let item = sender as? NSMenuItem {
            tag = item.tag
        } else if let control = sender as? NSControl {
            tag = control.tag
        } else {
            tag = 0
        }

        super.performTextFinderAction(sender)

        if let action = NSTextFinder.Action(rawValue: tag) {
            onFindAction?(action)
        }
    }
}

private extension NSAttributedString.Key {
    static let reviewID = NSAttributedString.Key("MDLightReviewID")
}

final class MarkerTextView: FindTrackingTextView {
    var onCommentClick: ((String) -> Void)?
    var hasFencedBlocks = false
    private var copyButtons: [Int: NSButton] = [:]
    private var positioningButtons = false

    // Only keep controls for code that's on screen, even for long notebooks.
    func updateCopyButtons() {
        guard !positioningButtons, let textStorage, let layoutManager, let textContainer else { return }
        positioningButtons = true
        defer { positioningButtons = false }
        var visible = Set<Int>()
        if hasFencedBlocks && !isHiddenOrHasHiddenAncestor && textStorage.length > 0 && !visibleRect.isEmpty {
            let origin = textContainerOrigin
            let rect = visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
            let glyphs = layoutManager.glyphRange(forBoundingRect: rect, in: textContainer)
            let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            textStorage.enumerateAttribute(.mdlightCodeBlock, in: chars, options: .longestEffectiveRangeNotRequired) { value, run, _ in
                guard let range = (value as? NSValue)?.rangeValue, range.length > 0,
                      run.location == range.location, visible.insert(range.location).inserted else { return }
                let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
                let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let button = copyButtons[range.location] ?? makeCopyButton(at: range.location)
                button.frame = NSRect(x: origin.x + textContainer.containerSize.width - 39,
                                      y: floor(origin.y + line.midY - 13), width: 26, height: 26)
            }
        }
        for key in copyButtons.keys where !visible.contains(key) {
            copyButtons.removeValue(forKey: key)?.removeFromSuperview()
        }
    }

    private func makeCopyButton(at offset: Int) -> NSButton {
        let image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code") ?? NSImage()
        let button = NSButton(image: image, target: self, action: #selector(copyBlock(_:)))
        button.isBordered = false
        button.tag = offset
        button.toolTip = "Copy code"
        button.contentTintColor = .secondaryLabelColor
        copyButtons[offset] = button
        addSubview(button)
        return button
    }

    @objc private func copyBlock(_ button: NSButton) {
        guard let storage = textStorage, button.tag < storage.length,
              let range = (storage.attribute(.mdlightCodeBlock, at: button.tag, effectiveRange: nil) as? NSValue)?.rangeValue,
              NSMaxRange(range) <= storage.length else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString((storage.string as NSString).substring(with: range), forType: .string)
        button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak button] in
            button?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code")
        }
    }

    var onMouseSelection: (() -> Void)?
    var onTaskClick: ((Int) -> Bool)?
    var highlighterCursor: NSCursor? {
        didSet {
            window?.invalidateCursorRects(for: self)
            if highlighterCursor == nil {
                NSCursor.iBeam.set()
            }
        }
    }

    // super.mouseDown runs the drag-selection tracking loop, so by the time it
    // returns the selection is final.
    override func mouseDown(with event: NSEvent) {
        var commentID: String?
        if event.clickCount == 1, let onTaskClick, let storage = textStorage, storage.length > 0,
           let layoutManager, let textContainer {
            var point = convert(event.locationInWindow, from: nil)
            point.x -= textContainerInset.width
            point.y -= textContainerInset.height
            var fraction: CGFloat = 0
            let index = layoutManager.characterIndex(for: point, in: textContainer, fractionOfDistanceBetweenInsertionPoints: &fraction)
            if index < storage.length,
               layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(
                   forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil
               ), in: textContainer).insetBy(dx: -3, dy: -2).contains(point) {
                if let sourceLocation = storage.attribute(.mdlightTaskToggle, at: index, effectiveRange: nil) as? Int,
                   onTaskClick(sourceLocation) { return }
                if storage.attribute(.link, at: index, effectiveRange: nil) == nil {
                    commentID = storage.attribute(.reviewID, at: index, effectiveRange: nil) as? String
                }
            }
        }
        super.mouseDown(with: event)
        if selectedRange().length > 0 {
            onMouseSelection?()
        } else if let commentID {
            onCommentClick?(commentID)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if let highlighterCursor {
            highlighterCursor.set()
            return
        }
        super.mouseMoved(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if let highlighterCursor {
            highlighterCursor.set()
            return
        }
        super.cursorUpdate(with: event)
    }
}
