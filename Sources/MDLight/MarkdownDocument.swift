import AppKit
import UniformTypeIdentifiers

@objc(MarkdownDocument)
final class MarkdownDocument: NSDocument {
    var markdownText = ""
    private var watcher: FileWatcher?

    var documentFormat: DocumentFormat {
        DocumentFormat.format(for: fileURL)
    }

    override var fileURL: URL? {
        didSet {
            if let fileURL, fileURL != oldValue, !windowControllers.isEmpty {
                RecentDocumentsStore.note(fileURL)
            }
            startWatching()
        }
    }

    private func startWatching() {
        watcher = nil
        guard let url = fileURL else { return }
        watcher = FileWatcher(url: url) { [weak self] in
            try? self?.reloadFromDiskIfChanged()
        }
    }

    // Adopts external edits (e.g. an agent updating a plan file) live, as long
    // as there are no unsaved local edits to clobber.
    func reloadFromDiskIfChanged() throws {
        guard let url = fileURL else { return }
        let data = try Data(contentsOf: url)
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)

        let diskDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard text != markdownText else {
            // Our own save (or a no-op write); just track the new mod date so
            // NSDocument doesn't warn about the file changing underneath us.
            if let diskDate { fileModificationDate = diskDate }
            return
        }
        guard !isDocumentEdited else { return }

        markdownText = text
        if let diskDate { fileModificationDate = diskDate }
        for controller in windowControllers {
            (controller as? MarkdownWindowController)?.applyExternalUpdate(text)
        }
    }

    override init() {
        super.init()
        hasUndoManager = true
    }

    override class var autosavesInPlace: Bool {
        false
    }

    override func makeWindowControllers() {
        if let fileURL { RecentDocumentsStore.note(fileURL) }
        let controller = MarkdownWindowController(markdownDocument: self)
        addWindowController(controller)
    }

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        for case let controller as MarkdownWindowController in windowControllers {
            controller.updateCommentSaveStatus()
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        syncTextFromOpenWindows()
        guard let data = markdownText.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return data
    }

    override func read(from data: Data, ofType typeName: String) throws {
        markdownText = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
    }

    override func fileNameExtension(forType typeName: String?, saveOperation: NSDocument.SaveOperationType) -> String? {
        if let existingExtension = fileURL?.pathExtension.lowercased(),
           DocumentFormat.supportedExtensions.contains(existingExtension) {
            return existingExtension
        }
        return documentFormat.preferredFilenameExtension
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        syncTextFromOpenWindows()
        let printInfo = NSPrintInfo(dictionary: printSettings)
        configure(printInfo: printInfo)
        return NSPrintOperation(view: printView(for: printInfo), printInfo: printInfo)
    }

    @objc func exportAsPDF(_ sender: Any?) {
        syncTextFromOpenWindows()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        var baseName = displayName ?? "Document"
        for ext in DocumentFormat.supportedExtensions where baseName.lowercased().hasSuffix(".\(ext)") {
            baseName = String(baseName.dropLast(ext.count + 1))
        }
        panel.nameFieldStringValue = baseName

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let printInfo = NSPrintInfo()
        configure(printInfo: printInfo)
        printInfo.jobDisposition = .save
        printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url

        let operation = NSPrintOperation(view: printView(for: printInfo), printInfo: printInfo)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.run()
    }

    private func configure(printInfo: NSPrintInfo) {
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.topMargin = 48
        printInfo.bottomMargin = 48
        printInfo.leftMargin = 56
        printInfo.rightMargin = 56
    }

    private func printView(for printInfo: NSPrintInfo) -> NSView {
        // Print on white regardless of the on-screen theme.
        var settings = ReadingSettings.load()
        settings.theme = .light

        let width = printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin
        settings.lineWidth = width
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        if documentFormat == .markdown {
            textView.textContainer?.replaceLayoutManager(MarkdownLayoutManager())
        }
        textView.minSize = .zero
        textView.maxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.drawsBackground = false

        let rendered = DocumentRenderer.render(
            markdownText,
            format: documentFormat,
            settings: settings,
            baseURL: fileURL?.deletingLastPathComponent()
        )
        textView.textStorage?.setAttributedString(rendered.attributedString)
        if let container = textView.textContainer, let layoutManager = textView.layoutManager {
            layoutManager.ensureLayout(for: container)
            let used = layoutManager.usedRect(for: container)
            textView.frame = NSRect(x: 0, y: 0, width: width, height: ceil(used.height))
        }
        return textView
    }

    func replaceTextFromEditor(_ text: String) {
        guard markdownText != text else { return }
        markdownText = text
        updateChangeCount(.changeDone)
    }

    private func syncTextFromOpenWindows() {
        for controller in windowControllers {
            (controller as? MarkdownWindowController)?.syncTextFromEditor()
        }
    }
}
