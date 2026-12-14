import AppKit

final class MarkdownLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if glyphsToShow.length > 0, let textStorage {
            let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            textStorage.enumerateAttribute(.mdlightInlineCode, in: characters) { value, range, _ in
                guard let color = value as? NSColor else { return }
                let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                color.setFill()
                enumerateLineFragments(forGlyphRange: glyphs) { line, _, container, lineGlyphs, _ in
                    let segment = NSIntersectionRange(glyphs, lineGlyphs)
                    let bounds = self.boundingRect(forGlyphRange: segment, in: container)
                    let font = (textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
                        ?? .monospacedSystemFont(ofSize: 14, weight: .regular)
                    let baseline = line.minY + self.location(forGlyphAt: segment.location).y
                    let height = font.ascender - font.descender + 2
                    let chip = NSRect(x: origin.x + bounds.minX - 1.5, y: origin.y + baseline - font.ascender - 1,
                                      width: bounds.width + 3, height: height)
                    NSBezierPath(roundedRect: chip, xRadius: 4, yRadius: 4).fill()
                }
            }
        }
        // Draw the native selection over the code background.
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }
}
