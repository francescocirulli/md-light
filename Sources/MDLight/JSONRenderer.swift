import AppKit

enum JSONRenderer {
    private struct Record {
        let sourceRange: NSRange
        let source: String
        let prettyPrinted: String?
    }

    private struct Style {
        let codeFont: NSFont
        let palette: ReaderPalette
        let codeParagraph: NSParagraphStyle
    }

    static func renderDocument(
        _ source: String,
        format: DocumentFormat,
        settings: ReadingSettings
    ) -> DocumentRenderResult {
        let style = makeStyle(settings: settings)
        let output = NSMutableAttributedString()
        var blocks: [RenderedBlock] = []

        switch format {
        case .json:
            let previewRange = appendRecord(
                source: source,
                prettyPrinted: prettyPrinted(source),
                to: output,
                style: style
            )
            if !source.isEmpty {
                blocks.append(RenderedBlock(
                    previewRange: previewRange,
                    sourceRange: NSRange(location: 0, length: (source as NSString).length)
                ))
            }
            return result(output: output, blocks: blocks, recordsCount: nil)

        case .jsonLines:
            let records = jsonLineRecords(in: source)
            for (index, record) in records.enumerated() {
                let previewRange = appendRecord(
                    source: record.source,
                    prettyPrinted: record.prettyPrinted,
                    to: output,
                    style: style
                )
                blocks.append(RenderedBlock(previewRange: previewRange, sourceRange: record.sourceRange))
                if index < records.count - 1 {
                    appendSeparator(to: output, style: style)
                }
            }
            return result(output: output, blocks: blocks, recordsCount: records.count)

        case .markdown:
            preconditionFailure("JSONRenderer only supports JSON document formats")
        }
    }

    private static func result(
        output: NSAttributedString,
        blocks: [RenderedBlock],
        recordsCount: Int?
    ) -> DocumentRenderResult {
        DocumentRenderResult(
            attributedString: output,
            headings: [],
            blocks: blocks,
            tasksTotal: 0,
            tasksCompleted: 0,
            recordsCount: recordsCount
        )
    }

    private static func makeStyle(settings: ReadingSettings) -> Style {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.12
        paragraph.paragraphSpacingBefore = 8
        paragraph.paragraphSpacing = 10
        paragraph.headIndent = 12
        paragraph.firstLineHeadIndent = 12
        return Style(
            codeFont: .monospacedSystemFont(ofSize: max(12, settings.fontSize - 1), weight: .regular),
            palette: ReaderPalette.palette(for: settings.theme),
            codeParagraph: paragraph
        )
    }

    @discardableResult
    private static func appendRecord(
        source: String,
        prettyPrinted: String?,
        to output: NSMutableAttributedString,
        style: Style
    ) -> NSRange {
        let start = output.length
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: style.codeFont,
            .foregroundColor: style.palette.foreground,
            .paragraphStyle: style.codeParagraph,
            .backgroundColor: style.palette.codeBackground
        ]

        if let prettyPrinted {
            let body = prettyPrinted.isEmpty ? " " : prettyPrinted
            let highlighted = CodeHighlighter.highlight(
                body,
                language: "json",
                attributes: baseAttributes,
                palette: style.palette
            ) ?? NSAttributedString(string: body, attributes: baseAttributes)
            output.append(highlighted)
        } else {
            var warningAttributes = baseAttributes
            warningAttributes[.foregroundColor] = NSColor.systemOrange
            warningAttributes[.font] = NSFont.monospacedSystemFont(
                ofSize: style.codeFont.pointSize,
                weight: .semibold
            )
            output.append(NSAttributedString(string: "⚠︎ Invalid JSON  ", attributes: warningAttributes))

            var sourceAttributes = baseAttributes
            sourceAttributes[.foregroundColor] = style.palette.codeComment
            output.append(NSAttributedString(string: source.isEmpty ? " " : source, attributes: sourceAttributes))
        }
        output.append(NSAttributedString(string: "\n", attributes: baseAttributes))
        return NSRange(location: start, length: output.length - start)
    }

    private static func appendSeparator(to output: NSMutableAttributedString, style: Style) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacingBefore = 1
        paragraph.paragraphSpacing = 1
        output.append(NSAttributedString(
            string: "────────────────────────────────\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .ultraLight),
                .foregroundColor: style.palette.secondary.withAlphaComponent(0.35),
                .paragraphStyle: paragraph
            ]
        ))
    }

    static func prettyPrinted(_ source: String) -> String? {
        guard let data = source.data(using: .utf8), !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let prettyData = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .withoutEscapingSlashes, .fragmentsAllowed]
              ) else {
            return nil
        }
        return String(data: prettyData, encoding: .utf8)
    }

    private static func jsonLineRecords(in source: String) -> [Record] {
        let text = source as NSString
        guard text.length > 0 else { return [] }

        var records: [Record] = []
        var location = 0
        while location < text.length {
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0
            text.getLineStart(
                &lineStart,
                end: &lineEnd,
                contentsEnd: &contentsEnd,
                for: NSRange(location: location, length: 0)
            )
            let range = NSRange(location: lineStart, length: contentsEnd - lineStart)
            let line = text.substring(with: range)
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                records.append(Record(
                    sourceRange: range,
                    source: line,
                    prettyPrinted: prettyPrinted(line)
                ))
            }
            guard lineEnd > location else { break }
            location = lineEnd
        }
        return records
    }
}
