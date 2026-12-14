import AppKit

enum JSONRenderer {
    private struct Style {
        let codeFont: NSFont
        let palette: ReaderPalette
        let codeAttributes: [NSAttributedString.Key: Any]
        let separator: NSAttributedString
    }

    static func renderDocument(
        _ source: String,
        format: DocumentFormat,
        settings: ReadingSettings
    ) -> DocumentRenderResult {
        let style = makeStyle(settings: settings)
        let output = NSMutableAttributedString()
        output.beginEditing()
        defer { output.endEditing() }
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
            let text = source as NSString
            var location = 0
            while location < text.length {
                var lineEnd = 0
                var contentsEnd = 0
                text.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd,
                                  for: NSRange(location: location, length: 0))
                let sourceRange = NSRange(location: location, length: contentsEnd - location)
                location = lineEnd
                let line = text.substring(with: sourceRange)
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                if !blocks.isEmpty { output.append(style.separator) }
                let previewRange = appendRecord(source: line, prettyPrinted: prettyPrinted(line), to: output, style: style)
                blocks.append(RenderedBlock(previewRange: previewRange, sourceRange: sourceRange))
            }
            return result(output: output, blocks: blocks, recordsCount: blocks.count)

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
        paragraph.lineHeightMultiple = 1.22
        paragraph.headIndent = 18
        let font = NSFont.monospacedSystemFont(ofSize: max(12, settings.fontSize - 1), weight: .regular)
        let palette = ReaderPalette.palette(for: settings.theme)
        let separatorStyle = NSMutableParagraphStyle()
        separatorStyle.paragraphSpacingBefore = 1
        separatorStyle.paragraphSpacing = 1
        return Style(
            codeFont: font,
            palette: palette,
            codeAttributes: [.font: font, .foregroundColor: palette.foreground, .paragraphStyle: paragraph],
            separator: NSAttributedString(string: "────────────────────────────────\n", attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .ultraLight),
                .foregroundColor: palette.secondary.withAlphaComponent(0.35),
                .paragraphStyle: separatorStyle
            ])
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
        let baseAttributes = style.codeAttributes

        if let prettyPrinted {
            let body = prettyPrinted.isEmpty ? " " : prettyPrinted
            if !CodeHighlighter.appendHighlighted(body, language: "json", attributes: baseAttributes,
                                                  palette: style.palette, to: output) {
                output.append(NSAttributedString(string: body, attributes: baseAttributes))
            }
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
}
