import AppKit

enum MarkdownSourceStyling {
    private static let heading = try! NSRegularExpression(pattern: #"^\h{0,3}#{1,6}(?:\h|$)"#)
    private static let marker = try! NSRegularExpression(pattern: #"^\h*(?:>+|[-+*]|\d+[.)])(?=\h|$)(?:\h+\[[ xX]\])?"#)
    private static let emphasis = try! NSRegularExpression(pattern: #"(?<![\w\\])(\*{1,3}|_{1,3}|~~|==)(?=\S).+?(?<=\S)\1"#)
    private static let link = try! NSRegularExpression(pattern: #"(?<!\\)!?\[[^\]]+\](?:\([^)]+\)|\[[^\]]*\])"#)
    private static let code = try! NSRegularExpression(pattern: #"(?<![\\\x60])(\x60+)(?!\x60).+?\1(?!\x60)"#)

    static func apply(to view: NSTextView, palette: ReaderPalette) {
        guard let layout = view.layoutManager, let storage = view.textStorage, storage.length > 0 else { return }
        let text = storage.string as NSString
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: text.length))
        var fence: (marker: String, language: String, bodyStart: Int)?
        var lineStart = 0

        func color(_ range: NSRange, _ color: NSColor) {
            layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
        }

        func highlightFenceBody(_ fence: (marker: String, language: String, bodyStart: Int), through end: Int) {
            let range = NSRange(location: fence.bodyStart, length: end - fence.bodyStart)
            guard range.length > 0, let highlighted = CodeHighlighter.highlight(
                text.substring(with: range), language: fence.language, attributes: [:], palette: palette
            ) else { return }
            highlighted.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: highlighted.length)) { value, run, _ in
                if let tint = value as? NSColor {
                    color(NSRange(location: range.location + run.location, length: run.length), tint)
                }
            }
        }

        while lineStart < text.length {
            var next = 0
            var end = 0
            text.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: lineStart, length: 0))
            let lineRange = NSRange(location: lineStart, length: end - lineStart)
            let line = text.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let open = fence {
                if ReviewFile.closesFence(trimmed, fence: open.marker) {
                    highlightFenceBody(open, through: lineStart)
                    color(lineRange, palette.secondary)
                    fence = nil
                }
            } else if let first = trimmed.first, first == "\u{60}" || first == "~",
                      trimmed.hasPrefix(String(repeating: first, count: 3)) {
                let marker = trimmed.prefix { $0 == first }
                let language = trimmed.dropFirst(marker.count).split(whereSeparator: \.isWhitespace).first
                fence = (String(marker), language?.lowercased() ?? "", next)
                color(lineRange, palette.secondary)
            } else if !trimmed.isEmpty {
                let localRange = NSRange(location: 0, length: lineRange.length)
                if trimmed.hasPrefix("<!--") {
                    color(lineRange, palette.codeComment)
                } else {
                    if heading.firstMatch(in: line, range: localRange) != nil { color(lineRange, palette.link) }
                    for (regex, tint) in [(marker, palette.secondary), (emphasis, palette.codeNumber),
                                          (link, palette.link), (code, palette.codeString)] {
                        regex.enumerateMatches(in: line, range: localRange) { match, _, _ in
                            guard let match else { return }
                            color(NSRange(location: lineStart + match.range.location, length: match.range.length), tint)
                        }
                    }
                }
            }
            lineStart = next
        }
        if let fence { highlightFenceBody(fence, through: text.length) }
    }
}

final class MarkdownSourceRuler: NSView {
    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private var lineStarts = [0]
    private(set) var preferredWidth: CGFloat = 42
    weak var textView: NSTextView?
    var palette = ReaderPalette.palette(for: .system)
    override var isFlipped: Bool { true }

    func updateLineStarts(from text: NSString) {
        lineStarts = [0]
        var offset = 0
        while offset < text.length {
            var end = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            if contentsEnd < end { lineStarts.append(end) }
            offset = end
        }
        let labelWidth = (String(lineStarts.count) as NSString).size(withAttributes: [.font: numberFont]).width
        preferredWidth = max(42, ceil(labelWidth) + 19)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        palette.background.setFill()
        dirtyRect.intersection(bounds).fill()
        palette.foreground.withAlphaComponent(0.10).setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let view = textView, let layout = view.layoutManager,
              let container = view.textContainer, let text = view.textStorage else { return }
        let origin = view.textContainerOrigin
        let visible = view.visibleRect
        let glyphs = layout.glyphRange(forBoundingRect: visible.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let activeLine = lineIndex(at: view.selectedRange().location)
        let visibleInRuler = convert(visible, from: view)
        for index in lineIndex(at: characters.location)..<lineStarts.count {
            let start = lineStarts[index]
            guard start <= min(text.length, NSMaxRange(characters)) else { break }
            let baseline: CGFloat
            if start == text.length {
                let font = view.font ?? numberFont
                baseline = layout.extraLineFragmentRect.minY + font.ascender
            } else {
                let glyph = layout.glyphIndexForCharacter(at: start)
                baseline = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y
            }
            let y = convert(NSPoint(x: 0, y: origin.y + baseline), from: view).y
            guard visibleInRuler.minY <= y, y <= visibleInRuler.maxY else { continue }
            let label = "\(index + 1)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: numberFont,
                .foregroundColor: activeLine == index ? palette.foreground : palette.secondary
            ]
            let width = label.size(withAttributes: attributes).width
            label.draw(at: NSPoint(x: bounds.maxX - width - 10, y: floor(y - numberFont.ascender)), withAttributes: attributes)
        }
    }

    private func lineIndex(at location: Int) -> Int {
        var lower = 0
        var upper = lineStarts.count
        while lower + 1 < upper {
            let middle = (lower + upper) / 2
            if lineStarts[middle] <= location {
                lower = middle
            } else {
                upper = middle
            }
        }
        return lower
    }
}
