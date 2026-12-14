import AppKit

enum MarkdownRendererTests {
    static func run(expect: (Bool, String) -> Void) {
        let settings = ReadingSettings(mode: .reader, font: .sans, theme: .light, fontSize: 17,
                                       lineWidth: 620, showOutline: true, markerPenName: "Yellow", showStats: true)
        func render(_ source: String) -> DocumentRenderResult {
            MarkdownRenderer.renderDocument(source, settings: settings)
        }

        let source = "📚 Notes\r\n=====\r\n\r\n## **Build** & test ##\r\n- [x] One\r\n  continued\r\n- [ ] Two"
        let result = render(source)
        let text = result.attributedString
        let nsSource = source as NSString
        expect(result.headings.map(\.title) == ["📚 Notes", "Build & test"], "outline uses the displayed text for both heading styles")
        expect(result.headings.last?.sourceLocation == nsSource.range(of: "##").location, "heading positions include both characters in CRLF")
        expect(result.tasksTotal == 2 && result.tasksCompleted == 1, "counts nested and wrapped tasks once")
        expect(text.string.contains("One continued"), "keeps wrapped list text together")
        let locations = ["☑", "☐"].compactMap { marker -> Int? in
            let offset = (text.string as NSString).range(of: marker).location
            guard offset != NSNotFound else { return nil }
            return text.attribute(.mdlightTaskToggle, at: offset, effectiveRange: nil) as? Int
        }
        expect(locations == ["- [x]", "- [ ]"].map { nsSource.range(of: $0).location }, "checkboxes map to the right UTF-16 offsets after emoji and CRLF")
        expect(result.blocks.map { nsSource.substring(with: $0.sourceRange) }.last == "- [ ] Two", "last source block maps back without a trailing newline")

        let paragraph = render("First\nline  \nnext\\\nlast\n\n\nSecond").attributedString.string
        expect(paragraph == "First line\u{2028}next\u{2028}last\nSecond\n", "keeps explicit breaks and uses paragraph spacing for blank lines")
        let inline = render(#"file_name_here \*literal\* and `` `code` ``"#).attributedString.string
        expect(inline == "file_name_here *literal* and `code`\n", "preserves identifier underscores, escapes, and literal backticks")
        let jump = render("[**Jump**](#quick-start)\n\nQuick start\n---")
        let url = jump.attributedString.attribute(.link, at: 0, effectiveRange: nil) as? URL
        expect(url?.fragment == jump.headings.first?.anchor && jump.headings.count == 1, "links to headings use readable anchors")
        expect(jump.attributedString.string.hasPrefix("Jump\n"), "parses markup inside link labels")

        let code = render("````md\n```sh\n  make test\n```\n````\n\nEnd").attributedString
        let range = (code.attribute(.mdlightCodeBlock, at: 0, effectiveRange: nil) as? NSValue)?.rangeValue
        expect(range.map { (code.string as NSString).substring(with: $0) } == "```sh\n  make test\n```", "copy range excludes the outer fence and preserves indentation")
        let block = code.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        expect(block?.textBlocks.count == 1 && code.string.hasSuffix("End\n"), "uses one native text block for multiline code")

        let palette = ReaderPalette.palette(for: .light)
        let unicodeCode = "// 🧪\r\nlet café = ٤"
        let colored = CodeHighlighter.highlight(unicodeCode, language: "swift", attributes: [:], palette: palette)
        expect(colored?.string == unicodeCode, "syntax highlighting preserves Unicode and CRLF")
        for (token, color) in [("let", palette.codeKeyword), ("٤", palette.codeNumber)] {
            let offset = (unicodeCode as NSString).range(of: token).location
            let renderedColor = colored?.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
            expect(renderedColor == color, "colors \(token) at its UTF-16 position")
        }

        let table = render("Left | Right\n--- | ---:\na\\|b | 2").attributedString
        expect(table.string.contains("a|b\n2") && !table.string.contains("---"), "tables accept optional outer pipes and escaped pipes")
        let right = (table.string as NSString).range(of: "Right")
        let style = table.attribute(.paragraphStyle, at: right.location, effectiveRange: nil) as? NSParagraphStyle
        expect(style?.alignment == .right && style?.textBlocks.count == 1, "preserves column alignment")
        expect(render("").attributedString.length == 0, "empty reader has no placeholder content in the file")
        expect(render("<mark></mark>").attributedString.string == "\n", "empty inline content has a safe paragraph terminator")
    }
}
