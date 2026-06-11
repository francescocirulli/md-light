import AppKit

enum MarkdownRenderer {
    private struct Style {
        let bodyFont: NSFont
        let boldFont: NSFont
        let italicFont: NSFont
        let codeFont: NSFont
        let palette: ReaderPalette
    }

    static func render(_ markdown: String, settings: ReadingSettings) -> NSAttributedString {
        let palette = ReaderPalette.palette(for: settings.theme)
        let bodyFont = baseFont(settings.font, size: settings.fontSize)
        let style = Style(
            bodyFont: bodyFont,
            boldFont: font(bodyFont, with: .boldFontMask),
            italicFont: font(bodyFont, with: .italicFontMask),
            codeFont: .monospacedSystemFont(ofSize: max(12, settings.fontSize - 1), weight: .regular),
            palette: palette
        )

        let output = NSMutableAttributedString()
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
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
                appendCodeBlock(codeLines.joined(separator: "\n"), to: output, style: style)
                index += 1
                continue
            }

            if trimmed.isEmpty {
                appendBlankLine(to: output, style: style)
                index += 1
                continue
            }

            if let heading = parseHeading(line) {
                appendInline(heading.text, to: output, baseFont: headingFont(level: heading.level, settings: settings), paragraph: paragraph(spacingBefore: heading.level == 1 ? 16 : 12, spacingAfter: 8, lineHeightMultiple: 1.08), style: style)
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
                appendListItem(listItem, to: output, style: style)
                index += 1
                continue
            }

            if let quote = parseBlockquote(line) {
                var quoteLines = [quote]
                index += 1
                while index < lines.count, let continuedQuote = parseBlockquote(lines[index]) {
                    quoteLines.append(continuedQuote)
                    index += 1
                }
                appendQuote(quoteLines.joined(separator: " "), to: output, style: style)
                continue
            }

            if looksLikeTableRow(line) {
                var tableLines = [line]
                index += 1
                while index < lines.count, looksLikeTableRow(lines[index]) {
                    tableLines.append(lines[index])
                    index += 1
                }
                appendCodeBlock(tableLines.joined(separator: "\n"), to: output, style: style)
                continue
            }

            var paragraphLines = [line]
            index += 1
            while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).isEmpty && !isBlockStart(lines[index]) {
                paragraphLines.append(lines[index])
                index += 1
            }
            appendInline(paragraphLines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " "), to: output, baseFont: style.bodyFont, paragraph: paragraph(spacingAfter: 10, lineHeightMultiple: 1.22), style: style)
            appendNewline(to: output, style: style)
        }

        return output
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

    private static func appendListItem(_ item: (marker: String, text: String, indent: Int), to output: NSMutableAttributedString, style: Style) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.18
        paragraphStyle.paragraphSpacing = 6
        paragraphStyle.headIndent = CGFloat(28 + item.indent * 18)
        paragraphStyle.firstLineHeadIndent = CGFloat(item.indent * 18)
        paragraphStyle.tabStops = [NSTextTab(textAlignment: .left, location: paragraphStyle.headIndent)]

        let prefix = "\(item.marker)\t"
        appendRaw(prefix, to: output, font: style.boldFont, color: style.palette.secondary, paragraph: paragraphStyle, background: nil)
        appendInline(item.text, to: output, baseFont: style.bodyFont, paragraph: paragraphStyle, style: style)
        appendNewline(to: output, style: style)
    }

    private static func appendQuote(_ text: String, to output: NSMutableAttributedString, style: Style) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.18
        paragraphStyle.paragraphSpacing = 8
        paragraphStyle.headIndent = 22
        paragraphStyle.firstLineHeadIndent = 22

        appendRaw("  ", to: output, font: style.bodyFont, color: style.palette.secondary, paragraph: paragraphStyle, background: nil)
        appendInline(text, to: output, baseFont: style.italicFont, paragraph: paragraphStyle, style: style)
        appendNewline(to: output, style: style)
    }

    private static func appendCodeBlock(_ code: String, to output: NSMutableAttributedString, style: Style) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.12
        paragraphStyle.paragraphSpacingBefore = 8
        paragraphStyle.paragraphSpacing = 10
        paragraphStyle.headIndent = 12
        paragraphStyle.firstLineHeadIndent = 12

        appendRaw(code.isEmpty ? " " : code, to: output, font: style.codeFont, color: style.palette.foreground, paragraph: paragraphStyle, background: style.palette.codeBackground)
        appendNewline(to: output, style: style)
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

            if remaining.hasPrefix("**"), let end = findDelimiter("**", in: remaining.dropFirst(2)) {
                appendStyled(String(remaining[remaining.index(remaining.startIndex, offsetBy: 2)..<end]), font: style.boldFont, attributes: attributes, to: output)
                remaining = remaining[remaining.index(end, offsetBy: 2)...]
                continue
            }

            if remaining.hasPrefix("__"), let end = findDelimiter("__", in: remaining.dropFirst(2)) {
                appendStyled(String(remaining[remaining.index(remaining.startIndex, offsetBy: 2)..<end]), font: style.boldFont, attributes: attributes, to: output)
                remaining = remaining[remaining.index(end, offsetBy: 2)...]
                continue
            }

            if remaining.first == "*", let end = remaining.dropFirst().firstIndex(of: "*") {
                appendStyled(String(remaining[remaining.index(after: remaining.startIndex)..<end]), font: style.italicFont, attributes: attributes, to: output)
                remaining = remaining[remaining.index(after: end)...]
                continue
            }

            if remaining.first == "_", let end = remaining.dropFirst().firstIndex(of: "_") {
                appendStyled(String(remaining[remaining.index(after: remaining.startIndex)..<end]), font: style.italicFont, attributes: attributes, to: output)
                remaining = remaining[remaining.index(after: end)...]
                continue
            }

            if remaining.first == "[", let closeBracket = remaining.firstIndex(of: "]") {
                let afterBracket = remaining[closeBracket...].dropFirst()
                if afterBracket.first == "(", let closeParen = afterBracket.firstIndex(of: ")") {
                    let title = String(remaining[remaining.index(after: remaining.startIndex)..<closeBracket])
                    let urlString = String(afterBracket[afterBracket.index(after: afterBracket.startIndex)..<closeParen])
                    var linkAttributes = attributes
                    linkAttributes[.foregroundColor] = style.palette.link
                    linkAttributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    if let url = URL(string: urlString) {
                        linkAttributes[.link] = url
                    }
                    output.append(NSAttributedString(string: title, attributes: linkAttributes))
                    remaining = afterBracket[afterBracket.index(after: closeParen)...]
                    continue
                }
            }

            let nextSpecial = remaining.dropFirst().firstIndex { character in
                character == "`" || character == "*" || character == "_" || character == "["
            } ?? remaining.endIndex
            let chunk = String(remaining[..<nextSpecial])
            output.append(NSAttributedString(string: chunk, attributes: attributes))
            remaining = remaining[nextSpecial...]
        }

        return output
    }

    private static func appendStyled(_ text: String, font: NSFont, attributes: [NSAttributedString.Key: Any], to output: NSMutableAttributedString) {
        var styled = attributes
        styled[.font] = font
        output.append(NSAttributedString(string: text, attributes: styled))
    }

    private static func findDelimiter(_ delimiter: String, in slice: Substring) -> String.Index? {
        slice.range(of: delimiter)?.lowerBound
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
            return ("•", String(trimmed.dropFirst(2)), leadingSpaces / 2)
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
