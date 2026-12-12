import AppKit
import Foundation

@main
enum JSONRendererTests {
    private static var failures = 0

    static func main() {
        MarkdownRendererTests.run { passed, message in expect(passed, message) }
        ReviewTests.run { passed, message in expect(passed, message) }
        testDocumentFormatDetection()
        testJSONPrettyPrintingAndHighlighting()
        testInvalidJSONFallback()
        testJSONLinesRecordsAndSourceRanges()
        testEmptyJSONLinesDocument()
        testDocumentRendererRouting()
        testDocumentTypeRegistration()

        if failures > 0 {
            fputs("\(failures) test(s) failed\n", stderr)
            exit(1)
        }
        print("All Markdown and JSON/JSONL tests passed")
    }

    private static var settings: ReadingSettings {
        ReadingSettings(
            mode: .reader,
            font: .mono,
            theme: .light,
            fontSize: 17,
            lineWidth: 760,
            showOutline: false,
            markerPenName: "Yellow",
            showStats: true
        )
    }

    private static func testDocumentFormatDetection() {
        expect(DocumentFormat.format(for: URL(fileURLWithPath: "/tmp/readme.md")) == .markdown, "detects Markdown")
        expect(DocumentFormat.format(for: URL(fileURLWithPath: "/tmp/config.JSON")) == .json, "detects JSON case-insensitively")
        expect(DocumentFormat.format(for: URL(fileURLWithPath: "/tmp/events.jsonl")) == .jsonLines, "detects JSONL")
        expect(DocumentFormat.format(for: URL(fileURLWithPath: "/tmp/events.ndjson")) == .jsonLines, "detects NDJSON")
        expect(DocumentFormat.supportedExtensions == Set(["md", "markdown", "mdown", "mkd", "json", "jsonl", "ndjson"]), "lists every supported extension")
    }

    private static func testJSONPrettyPrintingAndHighlighting() {
        let source = "[{\"name\":\"Ada\",\"enabled\":true,\"score\":42}]"
        let result = JSONRenderer.renderDocument(source, format: .json, settings: settings)
        let rendered = result.attributedString.string

        expect(rendered.contains("\n  {"), "pretty-prints JSON with a fixed two-space indent")
        expect(rendered.contains("\"name\" : \"Ada\""), "retains JSON object content")
        expect(result.blocks.count == 1, "treats a JSON document as one change-flash block")
        expect(result.recordsCount == nil, "does not report a JSONL record count for JSON")

        let keyRange = (rendered as NSString).range(of: "\"name\"")
        let keyColor = keyRange.location == NSNotFound
            ? nil
            : result.attributedString.attribute(.foregroundColor, at: keyRange.location, effectiveRange: nil) as? NSColor
        expect(keyColor?.isEqual(ReaderPalette.palette(for: .light).codeString) == true, "uses the existing JSON syntax highlighter")
    }

    private static func testInvalidJSONFallback() {
        let source = "{broken: true}"
        let result = JSONRenderer.renderDocument(source, format: .json, settings: settings)
        let rendered = result.attributedString.string

        expect(rendered.contains("⚠︎ Invalid JSON"), "marks an invalid JSON document")
        expect(rendered.contains(source), "keeps invalid JSON source visible")
        expect(result.blocks.first?.sourceRange == NSRange(location: 0, length: (source as NSString).length), "maps an invalid JSON block back to its source")
    }

    private static func testJSONLinesRecordsAndSourceRanges() {
        let source = "{\"id\":1}\r\n\r\nnot-json\r\n{\"id\":2}\r\n"
        let result = JSONRenderer.renderDocument(source, format: .jsonLines, settings: settings)
        let rendered = result.attributedString.string

        expect(result.recordsCount == 3, "counts non-empty JSONL records")
        expect(result.blocks.count == 3, "creates one change-flash block per JSONL record")
        expect(rendered.components(separatedBy: "────────────────────────────────").count - 1 == 2, "places a separator between JSONL records")
        expect(rendered.contains("⚠︎ Invalid JSON  not-json"), "falls back for a malformed JSONL record")

        let sourceText = source as NSString
        let mappedLines = result.blocks.map { sourceText.substring(with: $0.sourceRange) }
        expect(mappedLines == ["{\"id\":1}", "not-json", "{\"id\":2}"], "preserves UTF-16 source ranges across CRLF and blank lines")

        let previewText = rendered as NSString
        let previewRangesAreValid = result.blocks.allSatisfy {
            $0.previewRange.length > 0 && NSMaxRange($0.previewRange) <= previewText.length
        }
        expect(previewRangesAreValid, "produces valid preview ranges for change flashes")
    }

    private static func testEmptyJSONLinesDocument() {
        let result = JSONRenderer.renderDocument(" \n\t\r\n", format: .jsonLines, settings: settings)
        expect(result.recordsCount == 0, "reports zero records for blank JSONL")
        expect(result.blocks.isEmpty, "does not create blocks for blank JSONL lines")
    }

    private static func testDocumentRendererRouting() {
        let fixtureDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Tests/Fixtures")
        let jsonSource = try? String(
            contentsOf: fixtureDirectory.appendingPathComponent("sample.json"),
            encoding: .utf8
        )
        let jsonLinesSource = try? String(
            contentsOf: fixtureDirectory.appendingPathComponent("events.jsonl"),
            encoding: .utf8
        )

        let jsonResult = DocumentRenderer.render(jsonSource ?? "", format: .json, settings: settings)
        expect(jsonResult.attributedString.string.contains("\"project\" : \"md-light\""), "routes a JSON fixture to the JSON renderer")

        let jsonLinesResult = DocumentRenderer.render(jsonLinesSource ?? "", format: .jsonLines, settings: settings)
        expect(jsonLinesResult.recordsCount == 5, "routes every JSON Lines fixture record")
        expect(jsonLinesResult.attributedString.string.contains("⚠︎ Invalid JSON  not valid json"), "keeps a malformed fixture record visible")

        let markdownResult = DocumentRenderer.render("# Still Markdown", format: .markdown, settings: settings)
        expect(markdownResult.headings.first?.title == "Still Markdown", "keeps Markdown rendering intact")
    }

    private static func testDocumentTypeRegistration() {
        let plistURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any],
              let documentTypes = dictionary["CFBundleDocumentTypes"] as? [[String: Any]] else {
            expect(false, "loads document type registrations")
            return
        }

        let extensions = Set(documentTypes.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] })
        expect(extensions.isSuperset(of: ["json", "jsonl", "ndjson"]), "registers JSON, JSONL, and NDJSON with AppKit")

        let contentTypes = Set(documentTypes.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        expect(contentTypes.contains("public.json"), "registers the public JSON content type")
        expect(contentTypes.contains("com.francesco.mdlight.json-lines"), "registers the JSON Lines content type")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if condition() {
            print("✓ \(message)")
        } else {
            failures += 1
            fputs("✗ \(message)\n", stderr)
        }
    }
}
