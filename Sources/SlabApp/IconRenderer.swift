import AppKit
import SlabKit
import SwiftUI

/// Draws shortcut icons: the original app's icon, or another picture, optionally recolored,
/// with a label on top.
enum IconRenderer {
    static func baseIcon(for appURL: URL) -> NSImage {
        fileIcon(appURL.path)
    }

    /// The icon the Finder shows for the file at `path`.
    ///
    /// macOS draws the icon of an app it has not shown lately in the background, and hands out a
    /// placeholder (an empty tile with a dashed edge) until it is done. This waits for the real one.
    static func fileIcon(_ path: String, patience: TimeInterval = 2) -> NSImage {
        var icon = NSWorkspace.shared.icon(forFile: path)
        let deadline = Date().addingTimeInterval(patience)
        while isPlaceholder(icon), Date() < deadline {
            usleep(50_000)
            icon = NSWorkspace.shared.icon(forFile: path)
        }
        return icon
    }

    /// Whether `icon` looks like the placeholder: nothing but light grays around a nearly white
    /// middle. Checked at full size, because the small sizes of an icon are ready before the large ones.
    static func isPlaceholder(_ icon: NSImage) -> Bool {
        let side = 1024, step = 64
        guard let rep = render(base: icon, badge: nil, pixels: side),
              let middle = rep.colorAt(x: side / 2, y: side / 2),
              middle.alphaComponent > 0.9, middle.redComponent > 0.9 else { return false }
        for y in stride(from: step / 2, to: side, by: step) {
            for x in stride(from: step / 2, to: side, by: step) {
                // Only solid pixels: the bitmap is premultiplied, so soft edges read darker than they are.
                guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.95 else { continue }
                let parts = [color.redComponent, color.greenComponent, color.blueComponent]
                if parts.max()! - parts.min()! > 0.02 || parts.min()! < 0.75 { return false }
            }
        }
        return true
    }

    /// The picture at `path`: an image file, or the icon of an app. Nil if it cannot be read.
    static func customImage(at path: String) -> NSImage? {
        let expanded = Slab.expandTilde(path)
        guard FileManager.default.fileExists(atPath: expanded) else { return nil }
        if FileLinks.isDirectory(expanded) || expanded.hasSuffix(".app") {
            return fileIcon(expanded)
        }
        guard let image = NSImage(contentsOfFile: expanded), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        return image
    }

    /// The picture a shortcut's icon starts from: the one `style` names, or the app's icon.
    static func baseIcon(for appURL: URL, style: IconStyle?) -> NSImage {
        style?.imagePath.flatMap(customImage(at:)) ?? baseIcon(for: appURL)
    }

    /// Renders `base`, recolored as `style` says, plus `badge` into a square bitmap `pixels` wide.
    static func render(base: NSImage, style: IconStyle? = nil, badge: Badge?, pixels: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        // Pictures that are not square are fitted, not stretched.
        var frame = rect
        if base.size.width > 0, base.size.height > 0, abs(base.size.width - base.size.height) > 0.5 {
            let scale = min(rect.width / base.size.width, rect.height / base.size.height)
            let size = NSSize(width: base.size.width * scale, height: base.size.height * scale)
            frame = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        }
        let hints: [NSImageRep.HintKey: Any] = [.interpolation: NSImageInterpolation.high.rawValue]
        base.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: hints)
        if let tint = style?.tintColor.flatMap(NSColor.init(hex:)) {
            // The tint's hue and saturation over the picture's own light and dark, then the
            // picture's shape cut back out of the filled square.
            let cg = context.cgContext
            cg.saveGState()
            cg.setBlendMode(.color)
            cg.setFillColor(tint.cgColor)
            cg.fill(rect)
            cg.restoreGState()
            base.draw(in: frame, from: .zero, operation: .destinationIn, fraction: 1, respectFlipped: true, hints: hints)
        }
        if let badge, !badge.text.trimmingCharacters(in: .whitespaces).isEmpty {
            drawBadge(badge, in: rect)
        }
        context.flushGraphics()
        return rep
    }

    static func image(base: NSImage, style: IconStyle? = nil, badge: Badge?, pixels: Int = 256) -> NSImage {
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        if let rep = render(base: base, style: style, badge: badge, pixels: pixels) { image.addRepresentation(rep) }
        return image
    }

    private static func roundedFont(size: CGFloat) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: .heavy)
        if let descriptor = font.fontDescriptor.withDesign(.rounded), let rounded = NSFont(descriptor: descriptor, size: size) {
            return rounded
        }
        return font
    }

    private static func drawBadge(_ badge: Badge, in rect: NSRect) {
        let side = rect.width
        let text = badge.text.trimmingCharacters(in: .whitespaces)
        let fill = NSColor(hex: badge.backgroundColor) ?? .systemRed
        let ink = NSColor(hex: badge.textColor) ?? .white

        // Too small for words: a colored dot in the corner.
        if side < 64 {
            let diameter = side * 0.46
            let dot = NSRect(x: rect.maxX - diameter, y: rect.minY, width: diameter, height: diameter)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: dot).fill()
            fill.setFill()
            NSBezierPath(ovalIn: dot.insetBy(dx: side * 0.04, dy: side * 0.04)).fill()
            return
        }

        // A pill across the bottom edge of the icon. The text shrinks to fit, then gets clipped.
        let maxWidth = side * 0.86
        var fontSize = side * 0.16
        var label = NSAttributedString()
        while true {
            label = NSAttributedString(string: text, attributes: [.font: roundedFont(size: fontSize), .foregroundColor: ink])
            if label.size().width + fontSize * 1.1 <= maxWidth || fontSize <= side * 0.085 { break }
            fontSize -= side * 0.004
        }
        let textSize = label.size()
        let height = fontSize * 1.5
        let width = min(maxWidth, max(height, textSize.width + fontSize * 1.1))
        let pill = NSRect(x: rect.midX - width / 2, y: rect.minY + side * 0.05, width: width, height: height)
        let shape = NSBezierPath(roundedRect: pill, xRadius: height / 2, yRadius: height / 2)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = side * 0.025
        shadow.shadowOffset = NSSize(width: 0, height: -side * 0.01)
        shadow.set()
        fill.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        let rim = NSBezierPath(roundedRect: pill.insetBy(dx: side * 0.007, dy: side * 0.007), xRadius: height / 2, yRadius: height / 2)
        rim.lineWidth = side * 0.014
        NSColor.white.withAlphaComponent(0.92).setStroke()
        rim.stroke()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: pill.insetBy(dx: fontSize * 0.45, dy: 0)).addClip()
        label.draw(at: NSPoint(x: pill.midX - textSize.width / 2, y: pill.midY - textSize.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Writes `.icns` files from PNG renderings.
enum ICNSWriter {
    /// (OSType, pixel size) for each image in the file.
    static let entries: [(type: String, pixels: Int)] = [
        ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
        ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512),
    ]

    static func data(render: (Int) -> NSBitmapImageRep?) -> Data? {
        var pngs: [Int: Data] = [:]
        var body = Data()
        for entry in entries {
            if pngs[entry.pixels] == nil {
                guard let png = render(entry.pixels)?.representation(using: .png, properties: [:]) else { return nil }
                pngs[entry.pixels] = png
            }
            let png = pngs[entry.pixels]!
            body.append(contentsOf: Array(entry.type.utf8))
            body.appendBigEndian(UInt32(png.count + 8))
            body.append(png)
        }
        var file = Data("icns".utf8)
        file.appendBigEndian(UInt32(body.count + 8))
        file.append(body)
        return file
    }

    static func shortcutIcon(appURL: URL, style: IconStyle? = nil, badge: Badge?) -> Data? {
        let base = IconRenderer.baseIcon(for: appURL, style: style)
        return data { IconRenderer.render(base: base, style: style, badge: badge, pixels: $0) }
    }
}

/// Slab's own icon: two fanned cards, one of everything twice.
enum AppIconArt {
    static func render(pixels: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let unit = CGFloat(pixels) / 1024

        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
            NSRect(x: x * unit, y: y * unit, width: w * unit, height: h * unit)
        }

        // Background tile, on the standard macOS icon grid.
        let tile = NSBezierPath(roundedRect: rect(100, 100, 824, 824), xRadius: 185 * unit, yRadius: 185 * unit)
        NSGraphicsContext.saveGraphicsState()
        let drop = NSShadow()
        drop.shadowColor = NSColor.black.withAlphaComponent(0.28)
        drop.shadowBlurRadius = 24 * unit
        drop.shadowOffset = NSSize(width: 0, height: -10 * unit)
        drop.set()
        NSColor(hex: "#F4F1EA")!.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(hex: "#FFFDF8")!, ending: NSColor(hex: "#E9E4D8")!)?.draw(in: tile, angle: -90)

        // Two cards, fanned: shapes are drawn around the origin, then turned and moved into place.
        func placed(_ path: NSBezierPath, x: CGFloat, y: CGFloat, degrees: CGFloat) -> NSBezierPath {
            var transform = AffineTransform(translationByX: x * unit, byY: y * unit)
            transform.rotate(byDegrees: degrees)
            path.transform(using: transform)
            return path
        }
        func card(x: CGFloat, y: CGFloat, degrees: CGFloat) -> NSBezierPath {
            placed(NSBezierPath(roundedRect: rect(-180, -250, 360, 500), xRadius: 56 * unit, yRadius: 56 * unit), x: x, y: y, degrees: degrees)
        }
        func corner(x: CGFloat, y: CGFloat, degrees: CGFloat) -> NSBezierPath {
            placed(NSBezierPath(ovalIn: rect(-136, 150, 52, 52)), x: x, y: y, degrees: degrees)
        }
        let back = card(x: 418, y: 540, degrees: 12)
        let front = card(x: 606, y: 486, degrees: -8)
        NSGradient(starting: NSColor(hex: "#3E63DD")!, ending: NSColor(hex: "#6E56CF")!)?.draw(in: back, angle: -60)

        NSGraphicsContext.saveGraphicsState()
        let lift = NSShadow()
        lift.shadowColor = NSColor.black.withAlphaComponent(0.30)
        lift.shadowBlurRadius = 30 * unit
        lift.shadowOffset = NSSize(width: 0, height: -12 * unit)
        lift.set()
        NSColor(hex: "#F76B15")!.setFill()
        front.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(hex: "#FF8A4C")!, ending: NSColor(hex: "#E5484D")!)?.draw(in: front, angle: -60)

        // Where the cards overlap, a darker blend, so they read as two copies of one thing.
        NSGraphicsContext.saveGraphicsState()
        front.addClip()
        NSColor(hex: "#5B2A86")!.withAlphaComponent(0.55).setFill()
        back.fill()
        NSGraphicsContext.restoreGraphicsState()

        // A mark in the top corner of each card.
        NSColor.white.withAlphaComponent(0.9).setFill()
        corner(x: 418, y: 540, degrees: 12).fill()
        corner(x: 606, y: 486, degrees: -8).fill()

        context.flushGraphics()
        return rep
    }

    static func icnsData() -> Data? {
        ICNSWriter.data { render(pixels: $0) }
    }
}

extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { append(contentsOf: $0) }
    }
}

extension NSColor {
    /// `#RRGGBB` or `RRGGBB`.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        guard let color = usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int((color.redComponent * 255).rounded())
        let g = Int((color.greenComponent * 255).rounded())
        let b = Int((color.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}

extension Color {
    init(hex: String) {
        self.init(nsColor: NSColor(hex: hex) ?? .systemRed)
    }

    var hexString: String { NSColor(self).hexString }
}
