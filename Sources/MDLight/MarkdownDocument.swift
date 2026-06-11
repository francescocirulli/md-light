import AppKit

@objc(MarkdownDocument)
final class MarkdownDocument: NSDocument {
    var markdownText = ""

    override init() {
        super.init()
        hasUndoManager = true
    }

    override class var autosavesInPlace: Bool {
        false
    }

    override func makeWindowControllers() {
        let controller = MarkdownWindowController(markdownDocument: self)
        addWindowController(controller)
        controller.showWindow(self)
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
        "md"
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
