import AppKit

/// Run in a separate process with its own preferences and a WindowServer session.
@main
enum ToolbarTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        UserDefaults.standard.set(ReadingMode.reader.rawValue, forKey: "mode")
        UserDefaults.standard.set(false, forKey: "showOutline")

        let home = MarkdownDocument()
        let start = show(home)
        let document = MarkdownDocument()
        document.markdownText = "# Report\n\nSome text."
        let reader = show(document)
        verifyToolbar(reader, "opening a document from Home")
        start.selectEditorMode(nil)
        verifyToolbar(start, "starting a new document")
        reader.toggleDocumentToolbar(nil)
        precondition(reader.window?.toolbar?.isVisible == false)
        verifyToolbar(start, "hiding controls in a different window")
        reader.toggleDocumentToolbar(nil)
        verifyToolbar(reader, "restoring toolbar controls")
        start.selectReaderMode(nil)
        verifyToolbar(reader, "returning a different window to Home")
        precondition(start.window?.toolbar?.isVisible != true, "Home should have no document controls")

        let data = MarkdownDocument()
        data.fileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Tests/Fixtures/sample.json")
        data.markdownText = "{}"
        let json = show(data)
        verifyToolbar(json, "opening JSON alongside Markdown", markdown: false)
        verifyToolbar(reader, "keeping Markdown controls when JSON is open")

        let blank = MarkdownDocument()
        blank.fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("blank-\(UUID()).md")
        let emptyDocument = show(blank)
        verifyToolbar(emptyDocument, "opening a blank saved Markdown file")
        withExtendedLifetime([home, document, data, blank]) {}
    }

    private static func show(_ document: MarkdownDocument) -> MarkdownWindowController {
        let controller = MarkdownWindowController(markdownDocument: document)
        document.addWindowController(controller)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return controller
    }

    private static func verifyToolbar(_ controller: MarkdownWindowController, _ scenario: String, markdown: Bool = true) {
        guard let toolbar = controller.window?.toolbar, toolbar.isVisible else {
            fputs("Missing toolbar when \(scenario)\n", stderr)
            exit(1)
        }
        let visible = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
        let required: Set<NSToolbarItem.Identifier> = [.viewMode, .find, .appearance]
        let review: Set<NSToolbarItem.Identifier> = [.outline, .highlighter, .comments]
        guard required.isSubset(of: visible), markdown ? review.isSubset(of: visible) : review.isDisjoint(with: visible) else {
            fputs("Wrong controls when \(scenario) — \(visible)\n", stderr)
            exit(1)
        }
        print("✓ \(scenario)")
    }
}
