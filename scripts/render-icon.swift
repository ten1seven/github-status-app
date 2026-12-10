import AppKit

// Renders the app icon at 1024x1024 following the macOS icon grid:
// an 824pt rounded square centered on the canvas, with a soft shadow.
let canvas: CGFloat = 1024
let out = CommandLine.arguments[1]

guard let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("no context")
}
ctx.setAllowsAntialiasing(true)
ctx.interpolationQuality = .high

let tile: CGFloat = 824
let origin = (canvas - tile) / 2
let tileRect = CGRect(x: origin, y: origin, width: tile, height: tile)
let radius = tile * 0.2237
let tilePath = CGPath(roundedRect: tileRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: CGColor(gray: 0, alpha: 0.45))
ctx.addPath(tilePath)
ctx.setFillColor(CGColor(gray: 0.05, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Background gradient (deep charcoal to near-black)
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let colors = [CGColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1), CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: canvas / 2, y: tileRect.maxY), end: CGPoint(x: canvas / 2, y: tileRect.minY), options: [])

// Soft purple glow in the upper right, echoing the menu
let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                      colors: [CGColor(red: 0.64, green: 0.48, blue: 1.0, alpha: 0.30), CGColor(red: 0.64, green: 0.48, blue: 1.0, alpha: 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: tileRect.maxX - 120, y: tileRect.maxY - 120), startRadius: 0,
                       endCenter: CGPoint(x: tileRect.maxX - 120, y: tileRect.maxY - 120), endRadius: 620, options: [])

// Inner highlight edge
ctx.addPath(CGPath(roundedRect: tileRect.insetBy(dx: 3, dy: 3), cornerWidth: radius - 3, cornerHeight: radius - 3, transform: nil))
ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.07))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

// White GitHub mark (the menu bar glyph: Octicons mark-github, MIT), optically centered above the usage bar.
// Loaded from the asset catalog's SVG (NSImage reads SVG on macOS 14+), then filled white through its alpha.
let markPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "GitHubStatus/Assets.xcassets/GitHubMark.imageset/mark-github-16.svg"
guard let mark = NSImage(contentsOf: URL(fileURLWithPath: markPath)) else { fatalError("can't read \(markPath)") }
let unit: CGFloat = 24
let glyphWidth = 16 * unit
let glyphHeight = 16 * unit
let glyphOrigin = CGPoint(x: (canvas - glyphWidth) / 2, y: canvas / 2 - glyphHeight / 2 + 95)
let markRect = CGRect(x: glyphOrigin.x, y: glyphOrigin.y, width: glyphWidth, height: glyphHeight)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(gray: 0, alpha: 0.35))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
mark.draw(in: markRect)
NSGraphicsContext.restoreGraphicsState()
ctx.setBlendMode(.sourceIn)
ctx.setFillColor(CGColor(gray: 1, alpha: 1))
ctx.fill(markRect)
ctx.endTransparencyLayer()
ctx.restoreGState()

// Usage bar beneath the glyph: translucent track, purple fill
let barWidth: CGFloat = 430
let barHeight: CGFloat = 54
let barRect = CGRect(x: (canvas - barWidth) / 2, y: glyphOrigin.y - 100, width: barWidth, height: barHeight)
ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil))
ctx.setFillColor(CGColor(gray: 1, alpha: 0.16))
ctx.fillPath()
let fillRect = CGRect(x: barRect.minX, y: barRect.minY, width: barWidth * 0.42, height: barHeight)
ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil))
ctx.setFillColor(CGColor(red: 0.64, green: 0.48, blue: 1.0, alpha: 1))
ctx.fillPath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
