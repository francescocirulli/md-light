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
        verifyMarkdownModes(reader, document: document)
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
        controller.showWindow(document)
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

    private static func verifyMarkdownModes(_ controller: MarkdownWindowController, document: MarkdownDocument) {
        let original = document.markdownText
        let item = controller.window?.toolbar?.items.first { $0.itemIdentifier == .viewMode }
        guard let controls = (item?.view as? NSStackView)?.arrangedSubviews.compactMap({ $0 as? NSButton }),
              controls.count == 3 else {
            preconditionFailure("Missing labeled Markdown view control")
        }
        precondition(controls.map(\.title) == ["Preview", "Markdown", "Split"])
        controls[1].performClick(nil)
        guard let source = controller.window?.firstResponder as? NSTextView else {
            preconditionFailure("Markdown mode should focus the source editor")
        }
        precondition(source.isEditable && source.string == original)
        guard let scroll = source.enclosingScrollView,
              let ruler = scroll.superview?.subviews.first(where: { $0 is MarkdownSourceRuler }) else {
            preconditionFailure("Missing source line number gutter")
        }
        precondition(!ruler.isHidden && ruler.frame.maxX == scroll.frame.minX)
        let color = source.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil)
        precondition(color is NSColor, "Heading syntax should be styled in source")

        controls[0].performClick(nil)
        guard let preview = controller.window?.firstResponder as? NSTextView else {
            preconditionFailure("Preview mode should focus the rendered text")
        }
        precondition(!preview.isEditable && preview.string.hasPrefix("Report\n"))
        precondition(document.markdownText == original && !document.isDocumentEdited)
        print("✓ Markdown toolbar switches between styled source and read-only preview")
    }
}
