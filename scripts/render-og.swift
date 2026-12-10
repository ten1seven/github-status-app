// Renders docs/img/og.png, the 1200×630 social preview, from docs/img/reviews.jpg.
// Usage: swift scripts/render-og.swift
import AppKit

let W: CGFloat = 1200, H: CGFloat = 630
let image = NSImage(size: NSSize(width: W, height: H))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let bg = NSColor(red: 0.031, green: 0.031, blue: 0.043, alpha: 1)

// Near-black background with a merge-purple glow top right.
bg.setFill()
NSRect(x: 0, y: 0, width: W, height: H).fill()
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [NSColor(red: 0.64, green: 0.48, blue: 1.0, alpha: 0.42).cgColor, NSColor.clear.cgColor] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 980, y: 640), startRadius: 0, endCenter: CGPoint(x: 980, y: 640), endRadius: 700, options: [])

// The app icon, top left.
if let icon = NSImage(contentsOfFile: "docs/img/icon.png") {
    icon.draw(in: NSRect(x: 58, y: H - 128, width: 76, height: 76))
}

/// Draws text whose top edge sits at `top` (measured from the bottom, as AppKit does).
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ x: CGFloat, _ top: CGFloat, width: CGFloat = 640) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    let style = NSMutableParagraphStyle(); style.lineHeightMultiple = 0.92
    let string = NSAttributedString(string: s, attributes: [.font: rounded, .foregroundColor: color, .paragraphStyle: style, .kern: -size * 0.02])
    let height = ceil(string.boundingRect(with: NSSize(width: width, height: 1000), options: .usesLineFragmentOrigin).height)
    string.draw(in: NSRect(x: x, y: top - height, width: width, height: height))
}
let ink = NSColor(red: 0.95, green: 0.945, blue: 0.97, alpha: 1)
let muted = NSColor(red: 0.64, green: 0.63, blue: 0.70, alpha: 1)
text("GitHub Status", 32, .semibold, ink, 150, H - 72)
text("What needs you,\nat a glance.", 70, .heavy, ink, 68, H - 200, width: 740)

// The popup, fading at the bottom.
if let popup = NSImage(contentsOfFile: "docs/img/reviews.jpg") {
    let w: CGFloat = 380, h = w * popup.size.height / popup.size.width
    ctx.saveGState()
    ctx.translateBy(x: 780, y: H - 40)
    let rect = NSRect(x: 0, y: -h, width: w, height: h)
    let path = NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18)
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 60, color: NSColor.black.withAlphaComponent(0.8).cgColor)
    NSColor.black.setFill(); path.fill()
    ctx.setShadow(offset: .zero, blur: 0)
    path.addClip()
    popup.draw(in: rect)
    ctx.restoreGState()
}
let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [bg.cgColor, bg.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 170), options: [])
text("Reviews waiting on you, your PRs and their checks,\nActions runs and GitHub's status, in your menu bar.", 25, .regular, muted, 72, H - 395, width: 700)
text("Free · macOS 14+ · Unofficial, not affiliated with GitHub", 18, .medium, NSColor(red: 0.42, green: 0.41, blue: 0.48, alpha: 1), 72, 78)

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "docs/img/og.png"))
print("wrote docs/img/og.png \(rep.pixelsWide)x\(rep.pixelsHigh)")
