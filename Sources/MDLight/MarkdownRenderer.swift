import AppKit

struct OutlineHeading {
    let level: Int
    let title: String
    /// Character range of the heading in the rendered preview string (UTF-16).
    let previewRange: NSRange
    /// Character offset of the heading line in the markdown source (UTF-16).
    let sourceLocation: Int
}

/// A text-bearing block (paragraph, heading, list item, quote) with its range in
/// the rendered preview and the corresponding range in the markdown source.
struct RenderedBlock {
    let previewRange: NSRange
    let sourceRange: NSRange
}

struct MarkdownRenderResult {
    let attributedString: NSAttributedString
    let headings: [OutlineHeading]
    let blocks: [RenderedBlock]
    let tasksTotal: Int
    let tasksCompleted: Int
}

extension NSAttributedString.Key {
    /// Present on task-list checkbox glyphs; the value is the UTF-16 offset of
    /// the task's line in the markdown source.
    static let mdlightTaskToggle = NSAttributedString.Key("MDLightTaskToggle")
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

    static func renderDocument(_ markdown: String, settings: ReadingSettings, baseURL: URL? = nil) -> MarkdownRenderResult {
        let palette = ReaderPalette.palette(for: settings.theme)
        let bodyFont = baseFont(settings.font, size: settings.fontSize)
        let style = Style(
            bodyFont: bodyFont,
            boldFont: font(bodyFont, with: .boldFontMask),
            italicFont: font(bodyFont, with: .italicFontMask),
            codeFont: .monospacedSystemFont(ofSize: max(12, settings.fontSize - 1), weight: .regular),
            palette: palette,
            baseURL: baseURL,
            maxImageWidth: settings.lineWidth
        )

        let output = NSMutableAttributedString()
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0

        var headings: [OutlineHeading] = []
        var blocks: [RenderedBlock] = []
        var tasksTotal = 0
        var tasksCompleted = 0
        var lineOffsets: [Int] = []
        var runningOffset = 0
        for line in lines {
            lineOffsets.append(runningOffset)
            runningOffset += line.utf16.count + 1
        }

        func sourceRange(fromLine first: Int, toLine last: Int) -> NSRange {
            NSRange(location: lineOffsets[first], length: lineOffsets[last] + lines[last].utf16.count - lineOffsets[first])
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                let language = trimmed.dropFirst(3)
                    .trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: .whitespaces)
                    .first?
                    .lowercased() ?? ""
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                let code = codeLines.joined(separator: "\n")
                if language == "mermaid" {
                    appendMermaidBlock(code, to: output, style: style, theme: settings.theme)
                } else {
                    appendCodeBlock(code, to: output, style: style, language: language)
                }
                index += 1
                continue
            }

            if trimmed.isEmpty {
                appendBlankLine(to: output, style: style)
                index += 1
                continue
            }

            if let heading = parseHeading(line) {
                let renderedStart = output.length
                appendInline(heading.text, to: output, baseFont: headingFont(level: heading.level, settings: settings), paragraph: paragraph(spacingBefore: heading.level == 1 ? 16 : 12, spacingAfter: 8, lineHeightMultiple: 1.08), style: style)
                let previewRange = NSRange(location: renderedStart, length: output.length - renderedStart)
                headings.append(OutlineHeading(
                    level: heading.level,
                    title: heading.text,
                    previewRange: previewRange,
                    sourceLocation: lineOffsets[index]
                ))
                blocks.append(RenderedBlock(previewRange: previewRange, sourceRange: sourceRange(fromLine: index, toLine: index)))
                appendNewline(to: output, style: style)
                index += 1
                continue
            }

            if isHorizontalRule(trimmed) {
                appendRaw("──────────────", to: output, font: style.bodyFont, color: style.palette.secondary, paragraph: paragraph(spacingBefore: 10, spacingAfter: 10), background: nil)
                appendNewline(to: output, style: style)
                index += 1
                continue
            }

            if let listItem = parseListItem(line) {
                let isTask = listItem.marker == "☐" || listItem.marker == "☑"
                if isTask {
                    tasksTotal += 1
                    if listItem.marker == "☑" {
                        tasksCompleted += 1
                    }
                }
                let textRange = appendListItem(listItem, to: output, style: style, taskSourceLocation: isTask ? lineOffsets[index] : nil)
                blocks.append(RenderedBlock(previewRange: textRange, sourceRange: sourceRange(fromLine: index, toLine: index)))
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

            if looksLikeTableRow(line) {
                var tableLines = [line]
                index += 1
                while index < lines.count, looksLikeTableRow(lines[index]) {
                    tableLines.append(lines[index])
                    index += 1
                }
                appendTable(tableLines, to: output, style: style)
                continue
            }

            let paragraphStartLine = index
            var paragraphLines = [line]
            index += 1
            while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).isEmpty && !isBlockStart(lines[index]) {
                paragraphLines.append(lines[index])
                index += 1
            }
            let renderedStart = output.length
            appendInline(paragraphLines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " "), to: output, baseFont: style.bodyFont, paragraph: paragraph(spacingAfter: 10, lineHeightMultiple: 1.22), style: style)
            blocks.append(RenderedBlock(
                previewRange: NSRange(location: renderedStart, length: output.length - renderedStart),
                sourceRange: sourceRange(fromLine: paragraphStartLine, toLine: index - 1)
            ))
            appendNewline(to: output, style: style)
        }

        return MarkdownRenderResult(attributedString: output, headings: headings, blocks: blocks, tasksTotal: tasksTotal, tasksCompleted: tasksCompleted)
    }

    private static func appendInline(_ text: String, to output: NSMutableAttributedString, baseFont: NSFont, paragraph: NSParagraphStyle, style: Style) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: style.palette.foreground,
            .paragraphStyle: paragraph
        ]
        let parsed = parseInline(text, attributes: attributes, style: style)
        output.append(parsed)
    }

    @discardableResult
    private static func appendListItem(_ item: (marker: String, text: String, indent: Int), to output: NSMutableAttributedString, style: Style, taskSourceLocation: Int? = nil) -> NSRange {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.18
        paragraphStyle.paragraphSpacing = 6
        paragraphStyle.headIndent = CGFloat(28 + item.indent * 18)
        paragraphStyle.firstLineHeadIndent = CGFloat(item.indent * 18)
        paragraphStyle.tabStops = [NSTextTab(textAlignment: .left, location: paragraphStyle.headIndent)]

        let prefix = "\(item.marker)\t"
        let prefixStart = output.length
        appendRaw(prefix, to: output, font: style.boldFont, color: style.palette.secondary, paragraph: paragraphStyle, background: nil)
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
        paragraphStyle.lineHeightMultiple = 1.18
        paragraphStyle.paragraphSpacing = 8
        paragraphStyle.headIndent = 22
        paragraphStyle.firstLineHeadIndent = 22

        appendRaw("  ", to: output, font: style.bodyFont, color: style.palette.secondary, paragraph: paragraphStyle, background: nil)
        let textStart = output.length
        appendInline(text, to: output, baseFont: style.italicFont, paragraph: paragraphStyle, style: style)
        let textRange = NSRange(location: textStart, length: output.length - textStart)
        appendNewline(to: output, style: style)
        return textRange
    }

    private static func appendCodeBlock(_ code: String, to output: NSMutableAttributedString, style: Style, language: String = "") {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.12
        paragraphStyle.paragraphSpacingBefore = 8
        paragraphStyle.paragraphSpacing = 10
        paragraphStyle.headIndent = 12
        paragraphStyle.firstLineHeadIndent = 12

        let body = code.isEmpty ? " " : code
        let attributes: [NSAttributedString.Key: Any] = [
            .font: style.codeFont,
            .foregroundColor: style.palette.foreground,
            .paragraphStyle: paragraphStyle,
            .backgroundColor: style.palette.codeBackground
        ]
        if let highlighted = CodeHighlighter.highlight(body, language: language, attributes: attributes, palette: style.palette) {
            output.append(highlighted)
        } else {
            output.append(NSAttributedString(string: body, attributes: attributes))
        }
        appendNewline(to: output, style: style)
    }

    private static func appendMermaidBlock(_ source: String, to output: NSMutableAttributedString, style: Style, theme: ReaderTheme) {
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

        case .failed(let message):
            let errorStyle = paragraph(spacingBefore: 8, spacingAfter: 4)
            appendRaw("Mermaid diagram unavailable — \(message)", to: output, font: style.italicFont, color: style.palette.secondary, paragraph: errorStyle, background: style.palette.codeBackground)
            appendNewline(to: output, style: style)
            appendCodeBlock(source, to: output, style: style, language: "mermaid")
        }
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
        table.numberOfColumns = columnCount
        table.setContentWidth(100, type: .percentageValueType)

        let borderColor = style.palette.secondary.withAlphaComponent(0.35)

        for (rowIndex, row) in rows.enumerated() {
            let isHeader = hasHeader && rowIndex == 0
            for column in 0..<columnCount {
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setBorderColor(borderColor)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setWidth(7, type: .absoluteValueType, for: .padding)
                if isHeader {
                    block.backgroundColor = style.palette.codeBackground
                }

                let paragraphStyle = NSMutableParagraphStyle()
                paragraphStyle.textBlocks = [block]
                paragraphStyle.lineHeightMultiple = 1.1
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

        appendNewline(to: output, style: style)
    }

    private static func parseTableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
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

    private static func appendBlankLine(to output: NSMutableAttributedString, style: Style) {
        appendRaw("\n", to: output, font: style.bodyFont, color: style.palette.foreground, paragraph: paragraph(spacingAfter: 2), background: nil)
    }

    private static func appendNewline(to output: NSMutableAttributedString, style: Style) {
        appendRaw("\n", to: output, font: style.bodyFont, color: style.palette.foreground, paragraph: paragraph(), background: nil)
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
        let output = NSMutableAttributedString()
        var remaining = source[...]

        while !remaining.isEmpty {
            if remaining.first == "`", let end = remaining.dropFirst().firstIndex(of: "`") {
                let code = String(remaining[remaining.index(after: remaining.startIndex)..<end])
                var codeAttributes = attributes
                codeAttributes[.font] = style.codeFont
                codeAttributes[.backgroundColor] = style.palette.codeBackground
                output.append(NSAttributedString(string: code, attributes: codeAttributes))
                remaining = remaining[remaining.index(after: end)...]
                continue
            }

            if let emphasized = parseEmphasis(&remaining, attributes: attributes, style: style) {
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
                    output.append(NSAttributedString(string: title, attributes: linkAttributes))
                    remaining = afterBracket[afterBracket.index(after: closeParen)...]
                    continue
                }
            }

            let nextSpecial = remaining.dropFirst().firstIndex { character in
                character == "`" || character == "*" || character == "_" || character == "[" || character == "~" || character == "!" || character == "=" || character == "<"
            } ?? remaining.endIndex
            let chunk = String(remaining[..<nextSpecial])
            output.append(NSAttributedString(string: chunk, attributes: attributes))
            remaining = remaining[nextSpecial...]
        }

        return output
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
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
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
            unit == 32 || unit == 9 || unit == 10 || unit == 13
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
                nested[.font] = font(currentFont, with: delimiter.traits)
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

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let level = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let textStart = trimmed.index(trimmed.startIndex, offsetBy: level)
        guard textStart < trimmed.endIndex, trimmed[textStart] == " " else { return nil }
        return (level, String(trimmed[trimmed.index(after: textStart)...]))
    }

    private static func parseListItem(_ line: String) -> (marker: String, text: String, indent: Int)? {
        let leadingSpaces = line.prefix { $0 == " " }.count
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 2 else { return nil }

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
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == ">" else { return nil }
        return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    private static func isBlockStart(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("#")
            || trimmed.hasPrefix("```")
            || trimmed.hasPrefix("~~~")
            || parseListItem(line) != nil
            || parseBlockquote(line) != nil
            || isHorizontalRule(trimmed)
            || looksLikeTableRow(line)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let characters = Set(trimmed)
        return characters == ["-"] || characters == ["*"] || characters == ["_"]
    }

    private static func looksLikeTableRow(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.filter { $0 == "|" }.count >= 2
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
        case 1: multiplier = 2.0
        case 2: multiplier = 1.55
        case 3: multiplier = 1.28
        case 4: multiplier = 1.12
        default: multiplier = 1.0
        }
        return font(baseFont(settings.font, size: settings.fontSize * multiplier), with: .boldFontMask)
    }

    private static func font(_ font: NSFont, with trait: NSFontTraitMask) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: trait)
    }
}
