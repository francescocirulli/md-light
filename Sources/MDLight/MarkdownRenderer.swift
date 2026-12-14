import AppKit

extension NSAttributedString.Key {
    /// The rendered range of a fenced block, excluding its paragraph terminator.
    static let mdlightCodeBlock = NSAttributedString.Key("MDLightCodeBlock")

    /// Present on task-list checkbox glyphs; the value is the UTF-16 offset of
    /// the task's line in the markdown source.
    static let mdlightTaskToggle = NSAttributedString.Key("MDLightTaskToggle")
    static let mdlightInlineCode = NSAttributedString.Key("MDLightInlineCode")
}

enum MarkdownRenderer {
    private struct Style {
        let bodyFont: NSFont
        let boldFont: NSFont
        let italicFont: NSFont
        let codeFont: NSFont
        let palette: ReaderPalette
        let baseURL: URL?
        let maxImageWidth: CGFloat
    }

    static func render(_ markdown: String, settings: ReadingSettings, baseURL: URL? = nil) -> NSAttributedString {
        renderDocument(markdown, settings: settings, baseURL: baseURL).attributedString
    }

    static func renderDocument(_ markdown: String, settings: ReadingSettings, baseURL: URL? = nil) -> DocumentRenderResult {
        let palette = ReaderPalette.palette(for: settings.theme)
        let bodyFont = baseFont(settings.font, size: settings.fontSize)
        let style = Style(
            bodyFont: bodyFont,
            boldFont: font(bodyFont, with: .boldFontMask),
            italicFont: font(bodyFont, with: .italicFontMask),
            codeFont: .monospacedSystemFont(ofSize: max(11, settings.fontSize * 0.87), weight: .regular),
            palette: palette,
            baseURL: baseURL,
            maxImageWidth: settings.lineWidth
        )

        let output = NSMutableAttributedString()
        output.beginEditing()
        // Keep offsets in the original UTF-16 coordinate space, including CRLF.
        let source = markdown as NSString
        var lines: [String] = []
        var lineOffsets: [Int] = []
        let hasComments = source.range(of: ReviewComment.prefix, options: .literal).location != NSNotFound
        var review = ReviewFile()
        var offset = 0
        while offset < source.length {
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            lineOffsets.append(offset)
            let range = NSRange(location: offset, length: contentsEnd - offset)
            let line = source.substring(with: range)
            lines.append(line)
            if hasComments { review.read(line, at: range) }
            offset = end
        }
        var comments = review.comments
        let commentOffsets = Set(comments.map { $0.sourceRange.location })
        let bodyStyle = paragraph(spacingAfter: settings.fontSize * 0.85, lineHeightMultiple: 1.36)
        let headingFonts = (1...6).map { headingFont(level: $0, settings: settings) }
        var index = 0

        var headings: [OutlineHeading] = []
        var blocks: [RenderedBlock] = []
        var tasksTotal = 0
        var tasksCompleted = 0
        var pendingMermaidSources = Set<String>()
        var hasFencedBlocks = false

        func sourceRange(fromLine first: Int, toLine last: Int) -> NSRange {
            NSRange(location: lineOffsets[first], length: lineOffsets[last] + lines[last].utf16.count - lineOffsets[first])
        }

        while index < lines.count {
            if !commentOffsets.isEmpty && commentOffsets.contains(lineOffsets[index]) {
                index += 1
                continue
            }
            let line = lines[index]
            let trimmed = trim(line)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                hasFencedBlocks = true
                let startLine = index
                let start = output.length
                let fence = String(trimmed.prefix { $0 == trimmed.first })
                let language = trimmed.dropFirst(fence.count)
                    .trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: .whitespaces)
                    .first?
                    .lowercased() ?? ""
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index]
                    let closing = candidate.trimmingCharacters(in: .whitespaces)
                    if ReviewFile.closesFence(closing, fence: fence) {
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                let code = codeLines.joined(separator: "\n")
                if language == "mermaid" {
                    if appendMermaidBlock(code, to: output, style: style, theme: settings.theme) {
                        pendingMermaidSources.insert(code)
                    }
                } else {
                    appendCodeBlock(code, to: output, style: style, language: language)
                }
                blocks.append(RenderedBlock(previewRange: NSRange(location: start, length: output.length - start),
                                            sourceRange: sourceRange(fromLine: startLine, toLine: min(index, lines.count - 1)),
                                            supportsHighlight: false))
                index += 1
                continue
            }

            if trimmed.isEmpty {
                index += 1
                continue
            }

            var heading = parseHeading(line)
            let headingStart = index
            if heading == nil, index + 1 < lines.count,
               let level = underlineLevel(lines[index + 1]), !isBlockStart(line) {
                heading = (level, trimmed)
                index += 1
            }
            if let heading {
                let renderedStart = output.length
                let before = renderedStart == 0 ? 0 : settings.fontSize * (heading.level <= 2 ? 1.15 : 0.8)
                let after = settings.fontSize * (heading.level == 1 ? 0.85 : 0.52)
                let headingStyle = paragraph(spacingBefore: before, spacingAfter: after, lineHeightMultiple: 1.1)
                appendInline(heading.text, to: output, baseFont: headingFonts[heading.level - 1], paragraph: headingStyle, style: style)
                let previewRange = NSRange(location: renderedStart, length: output.length - renderedStart)
                headings.append(OutlineHeading(
                    level: heading.level,
                    title: output.mutableString.substring(with: previewRange),
                    previewRange: previewRange,
                    sourceLocation: lineOffsets[headingStart]
                ))
                blocks.append(RenderedBlock(previewRange: previewRange, sourceRange: sourceRange(fromLine: headingStart, toLine: headingStart)))
                appendNewline(to: output, style: style)
                index += 1
                continue
            }

            if isHorizontalRule(trimmed) {
                let rule = NSTextBlock()
                rule.setContentWidth(100, type: .percentageValueType)
                rule.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
                rule.setBorderColor(palette.foreground.withAlphaComponent(0.16))
                rule.setWidth(8, type: .absoluteValueType, for: .margin, edge: .minY)
                rule.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)
                let ruleStyle = NSMutableParagraphStyle()
                ruleStyle.textBlocks = [rule]
                appendRaw("\n", to: output, font: .systemFont(ofSize: 10), color: palette.secondary, paragraph: ruleStyle, background: nil)
                index += 1
                continue
            }

            if var listItem = parseListItem(line) {
                let start = index
                while index + 1 < lines.count {
                    let next = lines[index + 1]
                    guard next.first?.isWhitespace == true, !next.allSatisfy({ $0.isWhitespace }), !isBlockStart(next) else { break }
                    listItem.text += " " + next.trimmingCharacters(in: .whitespaces)
                    index += 1
                }
                let isTask = listItem.marker == "☐" || listItem.marker == "☑"
                if isTask {
                    tasksTotal += 1
                    if listItem.marker == "☑" {
                        tasksCompleted += 1
                    }
                }
                let endsList = index + 1 == lines.count || parseListItem(lines[index + 1]) == nil
                let textRange = appendListItem(listItem, to: output, style: style, endsList: endsList,
                                               taskSourceLocation: isTask ? lineOffsets[start] : nil)
                blocks.append(RenderedBlock(previewRange: textRange, sourceRange: sourceRange(fromLine: start, toLine: index)))
                index += 1
                continue
            }

            if let quote = parseBlockquote(line) {
                let quoteStartLine = index
                var quoteLines = [quote]
                index += 1
                while index < lines.count, let continuedQuote = parseBlockquote(lines[index]) {
                    quoteLines.append(continuedQuote)
                    index += 1
                }
                let textRange = appendQuote(quoteLines.joined(separator: " "), to: output, style: style)
                blocks.append(RenderedBlock(previewRange: textRange, sourceRange: sourceRange(fromLine: quoteStartLine, toLine: index - 1)))
                continue
            }

            if looksLikeTableRow(line) || startsTable(lines, at: index) {
                let startLine = index
                let start = output.length
                var tableLines = [line]
                index += 1
                while index < lines.count, lines[index].utf8.contains(124), !commentOffsets.contains(lineOffsets[index]),
                      looksLikeTableRow(lines[index]) || !isBlockStart(lines[index]) {
                    tableLines.append(lines[index])
                    index += 1
                }
                appendTable(tableLines, to: output, style: style)
                blocks.append(RenderedBlock(previewRange: NSRange(location: start, length: output.length - start),
                                            sourceRange: sourceRange(fromLine: startLine, toLine: index - 1),
                                            supportsHighlight: false))
                continue
            }

            let paragraphStartLine = index
            var paragraphLines = [line]
            index += 1
            while index < lines.count, !trim(lines[index]).isEmpty, !isBlockStart(lines[index]),
                  !startsTable(lines, at: index), !commentOffsets.contains(lineOffsets[index]) {
                paragraphLines.append(lines[index])
                index += 1
            }
            let renderedStart = output.length
            appendInline(joinLines(paragraphLines), to: output, baseFont: style.bodyFont, paragraph: bodyStyle, style: style)
            blocks.append(RenderedBlock(
                previewRange: NSRange(location: renderedStart, length: output.length - renderedStart),
                sourceRange: sourceRange(fromLine: paragraphStartLine, toLine: index - 1)
            ))
            appendNewline(to: output, style: style)
        }

        for index in comments.indices {
            let note = comments[index].note
            comments[index].previewRange = note.anchor(in: output.mutableString, blocks: blocks, lineOffsets: lineOffsets)
        }
        output.endEditing()
        return DocumentRenderResult(
            attributedString: output,
            headings: headings,
            blocks: blocks,
            tasksTotal: tasksTotal,
            tasksCompleted: tasksCompleted,
            recordsCount: nil,
            comments: comments,
            pendingMermaidSources: pendingMermaidSources,
            hasFencedBlocks: hasFencedBlocks
        )
    }

    private static func appendInline(_ text: String, to output: NSMutableAttributedString, baseFont: NSFont, paragraph: NSParagraphStyle, style: Style, color: NSColor? = nil) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: color ?? style.palette.foreground,
            .paragraphStyle: paragraph
        ]
        let parsed = parseInline(text, attributes: attributes, style: style)
        output.append(parsed)
    }

    @discardableResult
    private static func appendListItem(_ item: (marker: String, text: String, indent: Int), to output: NSMutableAttributedString, style: Style, endsList: Bool, taskSourceLocation: Int? = nil) -> NSRange {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.28
        paragraphStyle.paragraphSpacing = style.bodyFont.pointSize * (endsList ? 0.85 : 0.25)
        paragraphStyle.firstLineHeadIndent = CGFloat(min(item.indent, 6)) * style.bodyFont.pointSize * 1.15
        let markerFont = NSFont.monospacedDigitSystemFont(ofSize: style.bodyFont.pointSize * 0.9, weight: .medium)
        let markerWidth = (item.marker as NSString).size(withAttributes: [.font: markerFont]).width
        paragraphStyle.headIndent = paragraphStyle.firstLineHeadIndent + max(23, ceil(markerWidth) + 8)
        paragraphStyle.tabStops = [NSTextTab(textAlignment: .left, location: paragraphStyle.headIndent)]

        let prefix = "\(item.marker)\t"
        let prefixStart = output.length
        let markerColor = item.marker == "☑" ? style.palette.link : style.palette.secondary
        appendRaw(prefix, to: output, font: markerFont, color: markerColor, paragraph: paragraphStyle, background: nil)
        if let taskSourceLocation {
            let markerRange = NSRange(location: prefixStart, length: (item.marker as NSString).length)
            output.addAttribute(.mdlightTaskToggle, value: taskSourceLocation, range: markerRange)
            output.addAttribute(.cursor, value: NSCursor.pointingHand, range: markerRange)
        }
        let textStart = output.length
        appendInline(item.text, to: output, baseFont: style.bodyFont, paragraph: paragraphStyle, style: style)
        let textRange = NSRange(location: textStart, length: output.length - textStart)
        appendNewline(to: output, style: style)
        return textRange
    }

    @discardableResult
    private static func appendQuote(_ text: String, to output: NSMutableAttributedString, style: Style) -> NSRange {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.32
        let block = NSTextBlock()
        block.setContentWidth(100, type: .percentageValueType)
        block.setWidth(2, type: .absoluteValueType, for: .border, edge: .minX)
        block.setBorderColor(style.palette.foreground.withAlphaComponent(0.24))
        block.setWidth(14, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(12, type: .absoluteValueType, for: .margin, edge: .maxY)
        paragraphStyle.textBlocks = [block]
        let textStart = output.length
        appendInline(text, to: output, baseFont: style.bodyFont, paragraph: paragraphStyle, style: style, color: style.palette.secondary)
        let textRange = NSRange(location: textStart, length: output.length - textStart)
        appendNewline(to: output, style: style)
        return textRange
    }

    private static func appendCodeBlock(_ code: String, to output: NSMutableAttributedString, style: Style, language: String = "") {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.28
        let block = CodeBlock()
        block.setContentWidth(100, type: .percentageValueType)
        block.backgroundColor = style.palette.codeBackground
        block.setBorderColor(style.palette.foreground.withAlphaComponent(0.12))
        block.setWidth(14, type: .absoluteValueType, for: .padding)
        block.setWidth(42, type: .absoluteValueType, for: .padding, edge: .maxX)
        block.setWidth(12, type: .absoluteValueType, for: .margin, edge: .maxY)
        paragraphStyle.textBlocks = [block]

        let body = code.isEmpty ? " " : code
        let attributes: [NSAttributedString.Key: Any] = [
            .font: style.codeFont,
            .foregroundColor: style.palette.foreground,
            .paragraphStyle: paragraphStyle,
            .mdlightCodeBlock: NSValue(range: NSRange(location: output.length, length: code.utf16.count))
        ]
        if !CodeHighlighter.appendHighlighted(body, language: language, attributes: attributes, palette: style.palette, to: output) {
            output.append(NSAttributedString(string: body, attributes: attributes))
        }
        appendNewline(to: output, style: style)
    }

    /// Returns true while the diagram is queued for rendering.
    private static func appendMermaidBlock(_ source: String, to output: NSMutableAttributedString, style: Style, theme: ReaderTheme) -> Bool {
        switch MermaidRenderer.shared.image(for: source, theme: theme, palette: style.palette) {
        case .ready(let rawImage):
            let image = mermaidCardImage(rawImage, maxWidth: style.maxImageWidth, palette: style.palette)
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = NSRect(origin: .zero, size: image.size)

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .center
            paragraphStyle.paragraphSpacingBefore = 8
            paragraphStyle.paragraphSpacing = 12
            let attributed = NSMutableAttributedString(attachment: attachment)
            attributed.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSRange(location: 0, length: attributed.length))
            output.append(attributed)
            appendNewline(to: output, style: style)

        case .loading:
            let loadingStyle = paragraph(spacingBefore: 8, spacingAfter: 10)
            appendRaw("Rendering Mermaid diagram…", to: output, font: style.italicFont, color: style.palette.secondary, paragraph: loadingStyle, background: style.palette.codeBackground)
            appendNewline(to: output, style: style)
            return true

        case .failed(let message):
            let errorStyle = paragraph(spacingBefore: 8, spacingAfter: 4)
            appendRaw("Mermaid diagram unavailable — \(message)", to: output, font: style.italicFont, color: style.palette.secondary, paragraph: errorStyle, background: style.palette.codeBackground)
            appendNewline(to: output, style: style)
            appendCodeBlock(source, to: output, style: style, language: "mermaid")
        }
        return false
    }

    private static func mermaidCardImage(_ source: NSImage, maxWidth: CGFloat, palette: ReaderPalette) -> NSImage {
        let horizontalPadding: CGFloat = 18
        let verticalPadding: CGFloat = 16
        let availableWidth = max(120, maxWidth - horizontalPadding * 2)
        let scale = source.size.width > availableWidth ? availableWidth / source.size.width : 1
        let diagramSize = NSSize(width: floor(source.size.width * scale), height: floor(source.size.height * scale))
        let cardSize = NSSize(width: min(maxWidth, diagramSize.width + horizontalPadding * 2), height: diagramSize.height + verticalPadding * 2)

        return NSImage(size: cardSize, flipped: false) { rect in
            palette.codeBackground.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
            let imageRect = NSRect(
                x: floor((rect.width - diagramSize.width) / 2),
                y: verticalPadding,
                width: diagramSize.width,
                height: diagramSize.height
            )
            source.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            return true
        }
    }

    private static func appendTable(_ lines: [String], to output: NSMutableAttributedString, style: Style) {
        var rows = lines.map(parseTableCells)
        var alignments: [NSTextAlignment] = []
        var hasHeader = false

        if rows.count >= 2, !rows[1].isEmpty, rows[1].allSatisfy(isAlignmentSpec) {
            alignments = rows[1].map(alignment(from:))
            hasHeader = true
            rows.remove(at: 1)
        }

        let columnCount = rows.map(\.count).max() ?? 0
        guard columnCount > 0 else { return }

        let table = NSTextTable()
        table.collapsesBorders = true
        table.numberOfColumns = columnCount
        table.setContentWidth(100, type: .percentageValueType)

        let borderColor = style.palette.foreground.withAlphaComponent(0.14)

        for (rowIndex, row) in rows.enumerated() {
            let isHeader = hasHeader && rowIndex == 0
            for column in 0..<columnCount {
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setBorderColor(borderColor)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setWidth(10, type: .absoluteValueType, for: .padding)
                if isHeader {
                    block.backgroundColor = style.palette.codeBackground
                }

                let paragraphStyle = NSMutableParagraphStyle()
                paragraphStyle.textBlocks = [block]
                paragraphStyle.lineHeightMultiple = 1.19
                paragraphStyle.alignment = column < alignments.count ? alignments[column] : .left

                let attributes: [NSAttributedString.Key: Any] = [
                    .font: isHeader ? style.boldFont : style.bodyFont,
                    .foregroundColor: style.palette.foreground,
                    .paragraphStyle: paragraphStyle
                ]
                let text = column < row.count ? row[column] : ""
                // Each table cell is one paragraph; the trailing newline closes the block.
                output.append(parseInline(text.isEmpty ? " " : text, attributes: attributes, style: style))
                output.append(NSAttributedString(string: "\n", attributes: attributes))
            }
        }

        appendRaw("\n", to: output, font: .systemFont(ofSize: 9), color: style.palette.foreground, paragraph: paragraph(), background: nil)
    }

    private static func parseTableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        var cells: [String] = []
        var cell = ""
        for character in trimmed {
            if character == "|", cell.last == "\\" {
                cell.removeLast()
                cell.append("|")
            } else if character == "|" {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(character)
            }
        }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func isAlignmentSpec(_ cell: String) -> Bool {
        guard !cell.isEmpty else { return false }
        var body = cell[...]
        if body.first == ":" { body = body.dropFirst() }
        if body.last == ":" { body = body.dropLast() }
        return !body.isEmpty && body.allSatisfy { $0 == "-" }
    }

    private static func alignment(from cell: String) -> NSTextAlignment {
        let leading = cell.hasPrefix(":")
        let trailing = cell.hasSuffix(":")
        if leading && trailing { return .center }
        if trailing { return .right }
        return .left
    }

    private static func appendNewline(to output: NSMutableAttributedString, style: Style) {
        // Preserve the paragraph style through its terminator, especially for text blocks.
        let paragraphStyle = output.length > 0
            ? output.attribute(.paragraphStyle, at: output.length - 1, effectiveRange: nil) as? NSParagraphStyle
            : nil
        appendRaw("\n", to: output, font: style.bodyFont, color: style.palette.foreground, paragraph: paragraphStyle ?? paragraph(), background: nil)
    }

    private static func appendRaw(_ text: String, to output: NSMutableAttributedString, font: NSFont, color: NSColor, paragraph: NSParagraphStyle, background: NSColor?) {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        if let background {
            attributes[.backgroundColor] = background
        }
        output.append(NSAttributedString(string: text, attributes: attributes))
    }

    private static func parseInline(_ source: String, attributes: [NSAttributedString.Key: Any], style: Style) -> NSAttributedString {
        guard source.utf8.contains(where: isInlineMarker) else {
            return NSAttributedString(string: source, attributes: attributes)
        }
        let output = NSMutableAttributedString()
        var remaining = source[...]

        while !remaining.isEmpty {
            if remaining.first == "\\", let literal = remaining.dropFirst().first, literal.isASCII,
               literal.isPunctuation || literal.isSymbol {
                output.append(NSAttributedString(string: String(literal), attributes: attributes))
                remaining = remaining.dropFirst(2)
                continue
            }
            if remaining.first == "`" {
                let fence = remaining.prefix { $0 == "`" }
                let rest = remaining.dropFirst(fence.count)
                if let end = rest.range(of: fence) {
                    var code = rest[..<end.lowerBound]
                    if code.hasPrefix(" "), code.hasSuffix(" "), code.contains(where: { $0 != " " }) {
                        code = code.dropFirst().dropLast()
                    }
                    var codeAttributes = attributes
                    codeAttributes[.font] = style.codeFont
                    codeAttributes[.mdlightInlineCode] = codeAttributes.removeValue(forKey: .backgroundColor) ?? style.palette.codeBackground
                    output.append(NSAttributedString(string: String(code), attributes: codeAttributes))
                    remaining = rest[end.upperBound...]
                } else {
                    output.append(NSAttributedString(string: String(fence), attributes: attributes))
                    remaining = rest
                }
                continue
            }

            let intraword = remaining.first == "_" && remaining.startIndex > source.startIndex
                && source[source.index(before: remaining.startIndex)].isLetter
            if !intraword, let first = remaining.first, "*_~=".contains(first),
               let emphasized = parseEmphasis(&remaining, attributes: attributes, style: style) {
                output.append(emphasized)
                continue
            }

            if remaining.hasPrefix("<mark"), let tagEnd = remaining.firstIndex(of: ">") {
                let tag = String(remaining[..<tagEnd])
                let afterTag = remaining[remaining.index(after: tagEnd)...]
                if let closeRange = afterTag.range(of: "</mark>") {
                    let content = String(afterTag[..<closeRange.lowerBound])
                    let background = markBackground(fromTag: tag) ?? style.palette.marker
                    var marked = attributes
                    marked[.backgroundColor] = background
                    let currentForeground = (attributes[.foregroundColor] as? NSColor) ?? style.palette.foreground
                    marked[.foregroundColor] = readableForeground(on: background, current: currentForeground)
                    output.append(parseInline(content, attributes: marked, style: style))
                    remaining = afterTag[closeRange.upperBound...]
                    continue
                }
            }

            if remaining.hasPrefix("!"), remaining.dropFirst().first == "[" {
                let afterBang = remaining.dropFirst()
                if let closeBracket = afterBang.firstIndex(of: "]") {
                    let afterBracket = afterBang[closeBracket...].dropFirst()
                    if afterBracket.first == "(", let closeParen = afterBracket.firstIndex(of: ")") {
                        let alt = String(afterBang[afterBang.index(after: afterBang.startIndex)..<closeBracket])
                        let target = String(afterBracket[afterBracket.index(after: afterBracket.startIndex)..<closeParen])
                        output.append(imageString(target: target, alt: alt, attributes: attributes, style: style))
                        remaining = afterBracket[afterBracket.index(after: closeParen)...]
                        continue
                    }
                }
            }

            if remaining.first == "[", let closeBracket = remaining.firstIndex(of: "]") {
                let afterBracket = remaining[closeBracket...].dropFirst()
                if afterBracket.first == "(", let closeParen = afterBracket.firstIndex(of: ")") {
                    let title = String(remaining[remaining.index(after: remaining.startIndex)..<closeBracket])
                    let urlString = String(afterBracket[afterBracket.index(after: afterBracket.startIndex)..<closeParen])
                    var linkAttributes = attributes
                    linkAttributes[.foregroundColor] = style.palette.link
                    linkAttributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    if let url = resolveLink(urlString, baseURL: style.baseURL) {
                        linkAttributes[.link] = url
                    }
                    output.append(parseInline(title, attributes: linkAttributes, style: style))
                    remaining = afterBracket[afterBracket.index(after: closeParen)...]
                    continue
                }
            }

            let nextSpecial = remaining.dropFirst().utf8.firstIndex(where: isInlineMarker) ?? remaining.endIndex
            let chunk = String(remaining[..<nextSpecial])
            output.append(NSAttributedString(string: chunk, attributes: attributes))
            remaining = remaining[nextSpecial...]
        }

        return output
    }

    private static func isInlineMarker(_ byte: UInt8) -> Bool {
        switch byte {
        case 96, 42, 95, 91, 126, 33, 61, 60, 92: return true // ` * _ [ ~ ! = < \
        default: return false
        }
    }

    private static let imageCache = NSCache<NSString, NSImage>()

    private static func imageString(target: String, alt: String, attributes: [NSAttributedString.Key: Any], style: Style) -> NSAttributedString {
        if let image = loadedImage(for: target, style: style) {
            let attachment = NSTextAttachment()
            attachment.image = image
            let size = image.size
            let scale = size.width > style.maxImageWidth ? style.maxImageWidth / size.width : 1
            attachment.bounds = NSRect(x: 0, y: 0, width: floor(size.width * scale), height: floor(size.height * scale))

            let result = NSMutableAttributedString(attachment: attachment)
            if let paragraphStyle = attributes[.paragraphStyle] {
                result.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSRange(location: 0, length: result.length))
            }
            return result
        }

        var placeholder = attributes
        let currentFont = (attributes[.font] as? NSFont) ?? style.bodyFont
        placeholder[.font] = font(currentFont, with: .italicFontMask)
        placeholder[.foregroundColor] = style.palette.secondary
        let label = alt.isEmpty ? "image" : alt
        return NSAttributedString(string: "[\(label)]", attributes: placeholder)
    }

    private static func loadedImage(for target: String, style: Style) -> NSImage? {
        var path = target.trimmingCharacters(in: .whitespaces)
        if let titleStart = path.range(of: " \"") {
            path = String(path[..<titleStart.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if path.hasPrefix("<"), path.hasSuffix(">") {
            path = String(path.dropFirst().dropLast())
        }
        guard !path.isEmpty, !path.contains("://") else { return nil }

        let decoded = path.removingPercentEncoding ?? path
        let url: URL
        if decoded.hasPrefix("/") {
            url = URL(fileURLWithPath: decoded)
        } else if decoded.hasPrefix("~") {
            url = URL(fileURLWithPath: NSString(string: decoded).expandingTildeInPath)
        } else if let base = style.baseURL {
            url = base.appendingPathComponent(decoded).standardizedFileURL
        } else {
            return nil
        }

        let modified = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let cacheKey = "\(url.path)#\(modified)" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        guard let image = NSImage(contentsOf: url), image.isValid else { return nil }
        imageCache.setObject(image, forKey: cacheKey)
        return image
    }

    private static func resolveLink(_ target: String, baseURL: URL?) -> URL? {
        let trimmed = target.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("#") { return URL(string: trimmed) }
        if trimmed.contains("://") || trimmed.lowercased().hasPrefix("mailto:") {
            return URL(string: trimmed)
        }

        let decoded = trimmed.removingPercentEncoding ?? trimmed
        let pathPart = decoded.components(separatedBy: "#").first ?? decoded
        guard !pathPart.isEmpty else { return nil }
        if pathPart.hasPrefix("/") {
            return URL(fileURLWithPath: pathPart)
        }
        if pathPart.hasPrefix("~") {
            return URL(fileURLWithPath: NSString(string: pathPart).expandingTildeInPath)
        }
        if let base = baseURL {
            return base.appendingPathComponent(pathPart).standardizedFileURL
        }
        return URL(string: trimmed)
    }

    private static func markBackground(fromTag tag: String) -> NSColor? {
        guard let regex = try? NSRegularExpression(pattern: "background(?:-color)?\\s*:\\s*#([0-9a-fA-F]{6})"),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
              let hexRange = Range(match.range(at: 1), in: tag),
              let hex = Int(tag[hexRange], radix: 16) else {
            return nil
        }
        return NSColor(hex: hex)
    }

    // Keeps highlighted text legible: a light marker behind light dark-theme text
    // (or vice versa) swaps the foreground for a contrasting one.
    static func readableForeground(on background: NSColor, current: NSColor) -> NSColor {
        guard background.alphaComponent > 0.9,
              let bg = background.usingColorSpace(.sRGB),
              let fg = current.usingColorSpace(.sRGB) else {
            return current
        }
        func luminance(_ color: NSColor) -> CGFloat {
            0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        }
        let backgroundLuminance = luminance(bg)
        guard abs(backgroundLuminance - luminance(fg)) < 0.4 else { return current }
        return backgroundLuminance > 0.5 ? NSColor(hex: 0x1F2328) : NSColor(hex: 0xECEDEE)
    }

    /// Maps a range in a rendered block's text back to the block's markdown source.
    /// Walks both strings in parallel, skipping source-only characters (markup
    /// like **, [, ](url)) and treating whitespace runs as equivalent (paragraph
    /// lines are joined with single spaces when rendered).
    static func mapRenderedRangeToSource(rendered: String, source: String, start: Int, end: Int) -> (start: Int, end: Int)? {
        let renderedUnits = Array(rendered.utf16)
        let sourceUnits = Array(source.utf16)
        guard start >= 0, end <= renderedUnits.count, start < end else { return nil }

        func isWhitespace(_ unit: UInt16) -> Bool {
            unit == 32 || unit == 9 || unit == 10 || unit == 13 || unit == 0x2028
        }

        var matchedSource = [Int?](repeating: nil, count: renderedUnits.count)
        var sourceIndex = 0
        var renderedIndex = 0
        while renderedIndex < renderedUnits.count, sourceIndex < sourceUnits.count {
            if sourceUnits[sourceIndex] == renderedUnits[renderedIndex] {
                matchedSource[renderedIndex] = sourceIndex
                sourceIndex += 1
                renderedIndex += 1
                continue
            }
            if isWhitespace(sourceUnits[sourceIndex]), isWhitespace(renderedUnits[renderedIndex]) {
                matchedSource[renderedIndex] = sourceIndex
                while sourceIndex < sourceUnits.count, isWhitespace(sourceUnits[sourceIndex]) { sourceIndex += 1 }
                while renderedIndex < renderedUnits.count, isWhitespace(renderedUnits[renderedIndex]) { renderedIndex += 1 }
                continue
            }
            // Source-only character (markup); skip it.
            sourceIndex += 1
        }

        guard let firstMatched = (start..<end).first(where: { matchedSource[$0] != nil }),
              let lastMatched = (start..<end).reversed().first(where: { matchedSource[$0] != nil }),
              let mappedStart = matchedSource[firstMatched],
              let mappedEnd = matchedSource[lastMatched] else {
            return nil
        }
        return (mappedStart, mappedEnd + 1)
    }

    private static let emphasisDelimiters: [(token: String, traits: NSFontTraitMask, strike: Bool, marker: Bool)] = [
        ("***", [.boldFontMask, .italicFontMask], false, false),
        ("___", [.boldFontMask, .italicFontMask], false, false),
        ("**", .boldFontMask, false, false),
        ("__", .boldFontMask, false, false),
        ("~~", [], true, false),
        ("==", [], false, true),
        ("*", .italicFontMask, false, false),
        ("_", .italicFontMask, false, false)
    ]

    private static func parseEmphasis(_ remaining: inout Substring, attributes: [NSAttributedString.Key: Any], style: Style) -> NSAttributedString? {
        for delimiter in emphasisDelimiters {
            guard remaining.hasPrefix(delimiter.token) else { continue }
            let interior = remaining.dropFirst(delimiter.token.count)
            let end: String.Index?
            if delimiter.token.count == 1 {
                end = findSingleDelimiter(delimiter.token.first ?? "*", in: interior)
            } else {
                end = findDelimiter(delimiter.token, in: interior)
            }
            guard let end, end > interior.startIndex else { continue }

            let content = String(interior[..<end])
            var nested = attributes
            let currentFont = (attributes[.font] as? NSFont) ?? style.bodyFont
            if !delimiter.traits.isEmpty {
                if currentFont === style.bodyFont && delimiter.traits == .boldFontMask {
                    nested[.font] = style.boldFont
                } else if currentFont === style.bodyFont && delimiter.traits == .italicFontMask {
                    nested[.font] = style.italicFont
                } else {
                    nested[.font] = font(currentFont, with: delimiter.traits)
                }
            }
            if delimiter.strike {
                nested[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if delimiter.marker {
                nested[.backgroundColor] = style.palette.marker
                let currentForeground = (attributes[.foregroundColor] as? NSColor) ?? style.palette.foreground
                nested[.foregroundColor] = readableForeground(on: style.palette.marker, current: currentForeground)
            }
            remaining = interior[interior.index(end, offsetBy: delimiter.token.count - 1)...].dropFirst()
            return parseInline(content, attributes: nested, style: style)
        }
        return nil
    }

    private static func findDelimiter(_ delimiter: String, in slice: Substring) -> String.Index? {
        slice.range(of: delimiter)?.lowerBound
    }

    // Finds a closing single-character delimiter, skipping runs of the same
    // character so "*a **b** c*" closes at the final asterisk.
    private static func findSingleDelimiter(_ character: Character, in slice: Substring) -> String.Index? {
        var index = slice.startIndex
        while index < slice.endIndex {
            guard slice[index] == character else {
                index = slice.index(after: index)
                continue
            }
            var runEnd = slice.index(after: index)
            while runEnd < slice.endIndex, slice[runEnd] == character {
                runEnd = slice.index(after: runEnd)
            }
            if slice.distance(from: index, to: runEnd) == 1 {
                return index
            }
            index = runEnd
        }
        return nil
    }

    private static func trim(_ line: String) -> String {
        guard line.first?.isWhitespace == true || line.last?.isWhitespace == true else { return line }
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func joinLines(_ lines: [String]) -> String {
        var result = ""
        for (index, line) in lines.enumerated() {
            var part = trim(line)
            let slash = line.hasSuffix("\\") && !line.hasSuffix("\\\\")
            if index < lines.count - 1 {
                if slash { part.removeLast() }
                part += slash || line.hasSuffix("  ") ? "\u{2028}" : " "
            }
            result += part
        }
        return result
    }

    private static func underlineLevel(_ line: String) -> Int? {
        let trimmed = trim(line)
        guard let first = trimmed.first, first == "=" || first == "-", trimmed.allSatisfy({ $0 == first }) else { return nil }
        return first == "=" ? 1 : 2
    }

    private static func startsTable(_ lines: [String], at index: Int) -> Bool {
        guard index + 1 < lines.count, lines[index].utf8.contains(124), lines[index + 1].utf8.contains(124) else { return false }
        let separator = parseTableCells(lines[index + 1])
        return separator.count > 1 && separator.allSatisfy(isAlignmentSpec) && parseTableCells(lines[index]).count == separator.count
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let trimmed = trim(line)
        guard trimmed.first == "#" else { return nil }
        let level = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let textStart = trimmed.index(trimmed.startIndex, offsetBy: level)
        guard textStart < trimmed.endIndex, trimmed[textStart] == " " else { return nil }
        var text = trimmed[trimmed.index(after: textStart)...]
        if text.last == "#" {
            let suffix = text.reversed().prefix { $0 == "#" }
            let prefix = text.dropLast(suffix.count)
            if prefix.last == " " { text = prefix }
        }
        return (level, trim(String(text)))
    }

    private static func parseListItem(_ line: String) -> (marker: String, text: String, indent: Int)? {
        let trimmed = trim(line)
        guard let marker = trimmed.first, "-*+".contains(marker) || marker.isNumber, trimmed.utf8.count > 2 else { return nil }
        let leadingSpaces = line.prefix { $0 == " " }.count

        if let first = trimmed.first, "-*+".contains(first), trimmed.dropFirst().first == " " {
            let text = String(trimmed.dropFirst(2))
            if text.hasPrefix("[ ] ") {
                return ("☐", String(text.dropFirst(4)), leadingSpaces / 2)
            }
            if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
                return ("☑", String(text.dropFirst(4)), leadingSpaces / 2)
            }
            return ("•", text, leadingSpaces / 2)
        }

        var digitCount = 0
        for character in trimmed {
            if character.isNumber {
                digitCount += 1
            } else {
                break
            }
        }
        if digitCount > 0 {
            let markerIndex = trimmed.index(trimmed.startIndex, offsetBy: digitCount)
            if markerIndex < trimmed.endIndex, trimmed[markerIndex] == "." || trimmed[markerIndex] == ")" {
                let textIndex = trimmed.index(after: markerIndex)
                if textIndex < trimmed.endIndex, trimmed[textIndex] == " " {
                    return (String(trimmed.prefix(digitCount)) + ".", String(trimmed[trimmed.index(after: textIndex)...]), leadingSpaces / 2)
                }
            }
        }

        return nil
    }

    private static func parseBlockquote(_ line: String) -> String? {
        let trimmed = trim(line)
        guard trimmed.first == ">" else { return nil }
        return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    private static func isBlockStart(_ line: String) -> Bool {
        let trimmed = trim(line)
        guard let first = trimmed.first else { return false }
        switch first {
        case "#", ">": return true
        case "`": return trimmed.hasPrefix("```")
        case "~": return trimmed.hasPrefix("~~~")
        case "|": return looksLikeTableRow(trimmed)
        case "_": return isHorizontalRule(trimmed)
        case "-", "*": return isHorizontalRule(trimmed) || parseListItem(line) != nil
        default: return (first == "+" || first.isNumber) && parseListItem(line) != nil
        }
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        guard let first = trimmed.first, "-*_".contains(first), trimmed.utf8.count >= 3 else { return false }
        return trimmed.allSatisfy { $0 == first }
    }

    private static func looksLikeTableRow(_ line: String) -> Bool {
        let trimmed = trim(line)
        return trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.utf8.count > 1
    }

    private static func paragraph(spacingBefore: CGFloat = 0, spacingAfter: CGFloat = 0, lineHeightMultiple: CGFloat = 1.15) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = lineHeightMultiple
        style.paragraphSpacingBefore = spacingBefore
        style.paragraphSpacing = spacingAfter
        return style
    }

    private static func baseFont(_ family: ReaderFont, size: CGFloat) -> NSFont {
        switch family {
        case .sans:
            return .systemFont(ofSize: size)
        case .serif:
            return NSFont(name: "New York", size: size)
                ?? NSFont(name: "Georgia", size: size)
                ?? .systemFont(ofSize: size)
        case .mono:
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    private static func headingFont(level: Int, settings: ReadingSettings) -> NSFont {
        let multiplier: CGFloat
        switch level {
        case 1: multiplier = 1.82
        case 2: multiplier = 1.42
        case 3: multiplier = 1.18
        case 4: multiplier = 1.08
        default: multiplier = 1.0
        }
        let size = settings.fontSize * multiplier
        if settings.font == .sans {
            return .systemFont(ofSize: size, weight: level == 1 ? .bold : .semibold)
        }
        return font(baseFont(settings.font, size: size), with: .boldFontMask)
    }

    private static func font(_ font: NSFont, with trait: NSFontTraitMask) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: trait)
    }
}

private final class CodeBlock: NSTextBlock {
    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange charRange: NSRange, layoutManager: NSLayoutManager) {
        backgroundColor?.setFill()
        var rect = frameRect.insetBy(dx: 0.5, dy: 0.5)
        rect.size.height -= width(for: .margin, edge: .maxY)
        let outline = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        outline.fill()
        borderColor(for: .minX)?.setStroke()
        outline.lineWidth = 1
        outline.stroke()
    }
}
