import SwiftUI
import AppKit

enum GaugeStyle {
    /// Green below 60%, orange to 90%, red above.
    static func color(for fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: return .green
        case ..<0.9: return .orange
        default: return .red
        }
    }

    /// Merge-purple, used for the glow and accents when there's no gauge to colour by.
    static let brand = Color(red: 0.64, green: 0.48, blue: 1.0)

    /// GitHub's mark (Octicons `mark-github`, MIT), a vector template asset.
    static let mark: NSImage = NSImage(named: "GitHubMark") ?? NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)!

    /// Draws an image into a bitmap context, scaled to fit and centred in `box`.
    private static func draw(_ image: NSImage, fitting box: CGRect, in context: CGContext) {
        let factor = min(box.width / image.size.width, box.height / image.size.height)
        let fitted = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: box.midX - fitted.width / 2, y: box.midY - fitted.height / 2, width: fitted.width, height: fitted.height))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Rounded warning triangle sitting on the bottom-right of the mark, in glyph points.
    private static func badgeTriangle() -> CGPath {
        let points = [CGPoint(x: 8.6, y: 0.4), CGPoint(x: 17.6, y: 0.4), CGPoint(x: 13.1, y: 8.4)]
        let path = CGMutablePath()
        let radius: CGFloat = 0.9
        // Start mid-way along the base so every corner gets the same rounding.
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: points[0].y))
        for index in 1...3 {
            path.addArc(tangent1End: points[index % 3], tangent2End: points[(index + 1) % 3], radius: radius)
        }
        path.closeSubpath()
        return path
    }

    /// Draws a warning badge over the lower right of whatever is in the context: clears a gap around a
    /// triangle, fills it, then knocks out the exclamation mark. Template images only use alpha, so the
    /// gap and the knockout are what make the badge read against the mark.
    private static func drawWarningBadge(in context: CGContext) {
        let triangle = badgeTriangle()
        context.saveGState()
        context.setBlendMode(.clear)
        context.addPath(triangle)
        context.setLineWidth(2.8)
        context.setLineJoin(.round)
        context.drawPath(using: .fillStroke)
        context.restoreGState()

        context.addPath(triangle)
        context.fillPath()

        context.saveGState()
        context.setBlendMode(.clear)
        context.addPath(CGPath(roundedRect: CGRect(x: 12.45, y: 3.2, width: 1.3, height: 3.0), cornerWidth: 0.65, cornerHeight: 0.65, transform: nil))
        context.addEllipse(in: CGRect(x: 12.4, y: 1.25, width: 1.4, height: 1.4))
        context.fillPath()
        context.restoreGState()
    }

    /// Menu bar image: GitHub's mark (with a warning badge when `alert`), then an optional rounded gauge track.
    /// With no `tone` it's a template image that macOS tints like every other menu bar icon. With a tone the mark
    /// and badge are drawn in that status colour, using the light shade on a dark menu bar and the deep shade
    /// on a light one, and the gauge in a matching neutral. Drawn into a 2x bitmap.
    static func menuBarImage(fraction: Double?, alert: Bool, tone: MenuBarTone? = nil, darkBar: Bool = true) -> NSImage {
        let scale: CGFloat = 2
        // The badge hangs off the mark's lower right, so the glyph is a little wider while alerting.
        let glyphWidth: CGFloat = alert ? 18 : 16
        let bar = CGRect(x: glyphWidth + 3, y: 4, width: 30, height: 8)
        let size = CGSize(width: fraction != nil ? bar.maxX : glyphWidth, height: 16)

        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)!
        }
        context.scaleBy(x: scale, y: scale)
        let glyphColor = tone?.color(darkBar: darkBar) ?? CGColor(gray: 0, alpha: 1)
        // Template images only use alpha; coloured ones need a neutral that reads on this bar.
        let neutral = tone == nil ? CGColor(gray: 0, alpha: 1) : CGColor(gray: darkBar ? 1 : 0, alpha: darkBar ? 0.9 : 0.8)

        // Draw the glyph as a black shape in its own layer, then flood it with the status colour.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        // A hair under 16pt so the round mark sits at the same optical size as neighbouring icons.
        draw(mark, fitting: CGRect(x: 0.5, y: 0.5, width: 15, height: 15), in: context)
        if alert {
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            drawWarningBadge(in: context)
        }
        context.setBlendMode(.sourceIn)
        context.setFillColor(glyphColor)
        context.fill(CGRect(x: 0, y: 0, width: glyphWidth, height: size.height))
        context.endTransparencyLayer()

        if let fraction {
            context.setFillColor(neutral.copy(alpha: neutral.alpha * 0.3)!)
            context.addPath(CGPath(roundedRect: bar, cornerWidth: 4, cornerHeight: 4, transform: nil))
            context.fillPath()
            let clamped = max(0, min(1, fraction))
            if clamped > 0 {
                let inset = bar.insetBy(dx: 1.5, dy: 1.5)
                let fill = CGRect(x: inset.minX, y: inset.minY, width: max(inset.height, inset.width * clamped), height: inset.height)
                context.setFillColor(neutral)
                context.addPath(CGPath(roundedRect: fill, cornerWidth: inset.height / 2, cornerHeight: inset.height / 2, transform: nil))
                context.fillPath()
            }
        }

        guard let cgImage = context.makeImage() else { return NSImage(size: size) }
        let image = NSImage(cgImage: cgImage, size: size)
        image.isTemplate = tone == nil
        return image
    }
}

/// Status colour for the menu bar mark. Each has a light shade for dark menu bars and a deep shade for light
/// ones; each shade is at least 3.9:1 against its bar (3:1 is the minimum for icons).
enum MenuBarTone: Int, Comparable {
    case maintenance, monitoring, degraded, major

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init?(_ health: StatusPageSummary.Health) {
        switch health {
        case .operational: return nil
        case .maintenance: self = .maintenance
        case .monitoring: self = .monitoring
        case .degraded: self = .degraded
        case .major: self = .major
        }
    }

    func color(darkBar: Bool) -> CGColor {
        let hex: UInt32
        switch self {
        case .maintenance: hex = darkBar ? 0x93C5FF : 0x1D62C9
        case .monitoring: hex = darkBar ? 0xF7D774 : 0xA15F00
        case .degraded: hex = darkBar ? 0xFFB070 : 0xC04A00
        case .major: hex = darkBar ? 0xFF918A : 0xC42B2B
        }
        return CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Status dot for Statuspage component and indicator values.
struct StatusDot: View {
    let state: String?
    var size: CGFloat = 8

    static func color(for state: String?) -> Color {
        switch state {
        case "operational", "none": return CardTheme.positive
        case "degraded_performance", "minor": return .yellow
        case "partial_outage", "major": return .orange
        case "major_outage", "critical": return .red
        case "under_maintenance", "maintenance": return .blue
        default: return .gray
        }
    }

    var body: some View {
        Circle().fill(Self.color(for: state)).frame(width: size, height: size)
    }
}
