import AppKit
import ThermalGuardCore

/// Draws the dock icon that shows while the app is open: CPU temperature on a background colored by alert level.
/// The icon of the app file is drawn by scripts/logo.swift.
@MainActor
enum DockIcon {
    private static var lastKey = ""

    static func color(for level: AlertLevel) -> NSColor {
        switch level {
        case .normal: NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.24, alpha: 1)
        case .warning: NSColor(calibratedRed: 0.85, green: 0.65, blue: 0.0, alpha: 1)
        case .critical: NSColor(calibratedRed: 0.80, green: 0.10, blue: 0.10, alpha: 1)
        }
    }

    static func update(cpu: Double?, level: AlertLevel, force: Bool = false) {
        let text = cpu.map { "\(Int(TemperatureUnit.current.convert($0).rounded()))°" } ?? "--"
        let key = "\(text)-\(level)"
        guard force || key != lastKey else { return }
        lastKey = key
        // 256 px is enough for the dock and takes a quarter of the drawing work of 512 px.
        NSApp.applicationIconImage = render(text: text, caption: "CPU", level: level, size: 256)
    }

    static func render(text: String, caption: String, level: AlertLevel, size: CGFloat = 512) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            // Same inset and corner radius as standard macOS app icons.
            let box = rect.insetBy(dx: size * 0.1, dy: size * 0.1)
            let path = NSBezierPath(roundedRect: box, xRadius: size * 0.18, yRadius: size * 0.18)
            let base = color(for: level)
            NSGradient(starting: base.blended(withFraction: 0.25, of: .white)!, ending: base)!.draw(in: path, angle: -90)

            let big: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size * 0.30, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let t = NSAttributedString(string: text, attributes: big)
            let ts = t.size()
            t.draw(at: NSPoint(x: box.midX - ts.width / 2 + size * 0.03, y: box.midY - ts.height / 2 + size * 0.03))

            let small: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size * 0.09, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.75),
            ]
            let c = NSAttributedString(string: caption, attributes: small)
            let cs = c.size()
            c.draw(at: NSPoint(x: box.midX - cs.width / 2, y: box.minY + size * 0.08))
            return true
        }
    }

    static func writePNG(to path: String, size: Int, text: String, level: AlertLevel) {
        let img = render(text: text, caption: "CPU", level: level, size: CGFloat(size))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
