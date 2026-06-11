// Renders Resources/AppIcon.icns. Run via scripts/make-icon.sh.
import AppKit

let canvas: CGFloat = 1024

let image = NSImage(size: NSSize(width: canvas, height: canvas))
image.lockFocus()

// macOS-style squircle with ~10% margin and a soft shadow
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: canvas - inset * 2, height: canvas - inset * 2)
let squircle = NSBezierPath(roundedRect: rect, xRadius: 186, yRadius: 186)

NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.shadowBlurRadius = 34
shadow.set()
NSColor(srgbRed: 0.05, green: 0.32, blue: 0.81, alpha: 1).setFill()
squircle.fill()
NSGraphicsContext.current?.restoreGraphicsState()

let gradient = NSGradient(
    starting: NSColor(srgbRed: 0.33, green: 0.63, blue: 1.0, alpha: 1),
    ending: NSColor(srgbRed: 0.03, green: 0.36, blue: 0.92, alpha: 1)
)
gradient?.draw(in: squircle, angle: -90)

// Markdown mark: "M" with a download-style arrow beside it
let glyph = "M" as NSString
let font = NSFont.systemFont(ofSize: 470, weight: .heavy)
let attributes: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: NSColor.white
]
let glyphSize = glyph.size(withAttributes: attributes)
let arrowWidth: CGFloat = 150
let spacing: CGFloat = 56
let totalWidth = glyphSize.width + spacing + arrowWidth
let originX = (canvas - totalWidth) / 2
let originY = (canvas - glyphSize.height) / 2 + 14
glyph.draw(at: NSPoint(x: originX, y: originY), withAttributes: attributes)

// Arrow: vertical bar + triangle head, optically aligned with the M
let arrowX = originX + glyphSize.width + spacing
let arrowCenterX = arrowX + arrowWidth / 2
let capHeight = font.capHeight
let baselineY = originY - font.descender // descender is negative
let arrowTop = baselineY + capHeight
let arrowBottom = baselineY
let headHeight: CGFloat = 130
let barWidth: CGFloat = 74

NSColor.white.setFill()
NSBezierPath(rect: NSRect(
    x: arrowCenterX - barWidth / 2,
    y: arrowBottom + headHeight - 6,
    width: barWidth,
    height: arrowTop - arrowBottom - headHeight + 6
)).fill()

let head = NSBezierPath()
head.move(to: NSPoint(x: arrowX - 18, y: arrowBottom + headHeight))
head.line(to: NSPoint(x: arrowX + arrowWidth + 18, y: arrowBottom + headHeight))
head.line(to: NSPoint(x: arrowCenterX, y: arrowBottom - 8))
head.close()
head.fill()

image.unlockFocus()

guard
    let tiff = image.tiffRepresentation,
    let rep = NSBitmapImageRep(data: tiff),
    let png = rep.representation(using: .png, properties: [:])
else {
    fatalError("failed to render icon")
}
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
try! png.write(to: URL(fileURLWithPath: outPath))
print(outPath)
