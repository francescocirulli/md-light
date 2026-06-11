import AppKit

final class MarkdownWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate {
    private weak var markdownDocument: MarkdownDocument?
    private var settings = ReadingSettings.load()
    private var renderWorkItem: DispatchWorkItem?
    private var isApplyingDocumentText = false

    private let rootView = MarkdownRootView()
    private let toolbar = NSStackView()
    private let contentHost = PaneHostView()
    private let editorScrollView = NSScrollView()
    private let editorTextView = NSTextView()
    private let previewScrollView = NSScrollView()
    private let previewTextView = NSTextView()
    private let dividerView = SeparatorView()

    private lazy var modeControl = segmented(["Read", "Edit", "Split"], action: #selector(modeChanged(_:)))
    private lazy var fontControl = segmented(ReaderFont.allCases.map(\.rawValue), action: #selector(fontChanged(_:)))
    private lazy var fontSizeControl = segmented(ReadingSettings.fontSizeOptions.map { "\(Int($0))" }, action: #selector(fontSizeChanged(_:)))
    private lazy var widthControl = segmented(ReadingSettings.lineWidthOptions.map(\.title), action: #selector(widthChanged(_:)))
    private lazy var themeControl = segmented(ReaderTheme.allCases.map(\.rawValue), action: #selector(themeChanged(_:)))

    init(markdownDocument: MarkdownDocument) {
        self.markdownDocument = markdownDocument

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
        applyDocumentText(markdownDocument.markdownText)
        applySettings(renderImmediately: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            self?.refreshLayout()
            self?.renderPreview()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        NSApp.activate(ignoringOtherApps: true)
    }

    func syncTextFromEditor() {
        markdownDocument?.replaceTextFromEditor(editorTextView.string)
    }

    func textDidChange(_ notification: Notification) {
        guard !isApplyingDocumentText else { return }
        markdownDocument?.replaceTextFromEditor(editorTextView.string)
        scheduleRender()
    }

    func windowDidResize(_ notification: Notification) {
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
        setupToolbar()
        setupEditor()
        setupPreview()

        contentHost.editorView = editorScrollView
        contentHost.previewView = previewScrollView
        contentHost.dividerView = dividerView
        contentHost.addSubview(dividerView)
        contentHost.addSubview(editorScrollView)
        contentHost.addSubview(previewScrollView)

        rootView.addSubview(toolbar)
        rootView.addSubview(contentHost)
    }

    private func setupToolbar() {
        toolbar.orientation = .vertical
        toolbar.alignment = .leading
        toolbar.spacing = 7
        toolbar.edgeInsets = NSEdgeInsets(top: 9, left: 12, bottom: 8, right: 12)

        let rowOne = NSStackView()
        rowOne.orientation = .horizontal
        rowOne.alignment = .centerY
        rowOne.spacing = 9

        rowOne.addArrangedSubview(label("Mode"))
        rowOne.addArrangedSubview(modeControl)
        rowOne.addArrangedSubview(spacer(width: 18))
        rowOne.addArrangedSubview(label("Font"))
        rowOne.addArrangedSubview(fontControl)
        rowOne.addArrangedSubview(label("Size"))
        rowOne.addArrangedSubview(fontSizeControl)

        let rowTwo = NSStackView()
        rowTwo.orientation = .horizontal
        rowTwo.alignment = .centerY
        rowTwo.spacing = 9

        rowTwo.addArrangedSubview(label("Width"))
        rowTwo.addArrangedSubview(widthControl)
        rowTwo.addArrangedSubview(spacer(width: 18))
        rowTwo.addArrangedSubview(label("Theme"))
        rowTwo.addArrangedSubview(themeControl)

        toolbar.addArrangedSubview(rowOne)
        toolbar.addArrangedSubview(rowTwo)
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
        editorTextView.textContainerInset = NSSize(width: 22, height: 22)
        editorTextView.allowsUndo = true
        editorTextView.isRichText = false
        editorTextView.isAutomaticQuoteSubstitutionEnabled = false
        editorTextView.isAutomaticDashSubstitutionEnabled = false
        editorTextView.isAutomaticTextReplacementEnabled = false
        editorTextView.delegate = self

        editorScrollView.documentView = editorTextView
    }

    private func setupPreview() {
        previewScrollView.hasVerticalScroller = true
        previewScrollView.hasHorizontalScroller = false
        previewScrollView.autohidesScrollers = true
        previewScrollView.borderType = .noBorder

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
        previewTextView.delegate = self

        previewScrollView.documentView = previewTextView
    }

    private func applyDocumentText(_ text: String) {
        isApplyingDocumentText = true
        editorTextView.string = text
        isApplyingDocumentText = false
    }

    private func applySettings(renderImmediately: Bool) {
        settings.save()
        syncControls()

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
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = palette.background.cgColor
        contentHost.palette = palette

        editorTextView.backgroundColor = palette.background
        editorTextView.textColor = palette.foreground
        editorTextView.insertionPointColor = palette.foreground
        editorTextView.font = .monospacedSystemFont(ofSize: max(12, settings.fontSize - 1), weight: .regular)

        previewTextView.backgroundColor = palette.background
        previewTextView.textColor = palette.foreground

        editorScrollView.backgroundColor = palette.background
        previewScrollView.backgroundColor = palette.background

        refreshLayout()

        renderImmediately ? renderPreview() : scheduleRender()
    }

    private func syncControls() {
        modeControl.selectedSegment = settings.mode.rawValue
        fontControl.selectedSegment = ReaderFont.allCases.firstIndex(of: settings.font) ?? 0
        fontSizeControl.selectedSegment = ReadingSettings.fontSizeOptions.firstIndex(of: settings.fontSize) ?? 2
        widthControl.selectedSegment = ReadingSettings.lineWidthOptions.firstIndex(where: { $0.width == settings.lineWidth }) ?? 1
        themeControl.selectedSegment = ReaderTheme.allCases.firstIndex(of: settings.theme) ?? 0
    }

    private func updatePreviewGeometry() {
        let viewportWidth = max(1, previewScrollView.contentView.bounds.width)
        let readableWidth = min(settings.lineWidth, max(240, viewportWidth - 48))
        let horizontalInset = max(24, (viewportWidth - readableWidth) / 2)
        previewTextView.textContainer?.containerSize = NSSize(width: readableWidth, height: CGFloat.greatestFiniteMagnitude)
        previewTextView.textContainerInset = NSSize(width: horizontalInset, height: 32)
    }

    private func refreshLayout() {
        let rootBounds = rootView.bounds
        let toolbarHeight: CGFloat = 82
        guard rootBounds.width > 0, rootBounds.height > toolbarHeight else {
            DispatchQueue.main.async { [weak self] in
                self?.refreshLayout()
            }
            return
        }

        toolbar.frame = NSRect(x: 0, y: rootBounds.height - toolbarHeight, width: rootBounds.width, height: toolbarHeight)
        contentHost.frame = NSRect(x: 0, y: 0, width: rootBounds.width, height: rootBounds.height - toolbarHeight)

        let contentBounds = contentHost.bounds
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
            editorScrollView.frame = contentBounds
        case .split:
            editorScrollView.isHidden = false
            dividerView.isHidden = false
            previewScrollView.isHidden = false
            let dividerWidth: CGFloat = 1
            let editorWidth = floor((contentBounds.width - dividerWidth) * 0.48)
            let previewWidth = contentBounds.width - editorWidth - dividerWidth
            editorScrollView.frame = NSRect(x: contentBounds.minX, y: contentBounds.minY, width: editorWidth, height: contentBounds.height)
            dividerView.frame = NSRect(x: contentBounds.minX + editorWidth, y: contentBounds.minY, width: dividerWidth, height: contentBounds.height)
            previewScrollView.frame = NSRect(x: contentBounds.minX + editorWidth + dividerWidth, y: contentBounds.minY, width: previewWidth, height: contentBounds.height)
        }

        toolbar.layoutSubtreeIfNeeded()
        contentHost.layoutSubtreeIfNeeded()
        updatePreviewGeometry()
    }

    private func scheduleRender() {
        renderWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.renderPreview()
        }
        renderWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    private func renderPreview() {
        let rendered = MarkdownRenderer.render(editorTextView.string, settings: settings)
        previewTextView.textStorage?.setAttributedString(rendered)
        previewTextView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    private func setMode(_ mode: ReadingMode) {
        settings.mode = mode
        applySettings(renderImmediately: false)
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        setMode(ReadingMode(rawValue: sender.selectedSegment) ?? .reader)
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

    private func spacer(width: CGFloat) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        return view
    }
}

private final class MarkdownRootView: NSView {}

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
