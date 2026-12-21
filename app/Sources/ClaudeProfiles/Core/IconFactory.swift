import AppKit
import CoreImage

/// Claude's icon, tinted per profile color. Used for the cards, the menu bar
/// list, the clone's Finder icon (which the Dock shows) and the launchers.
/// Every rendered size is cached: views ask for icons on every redraw.
enum IconFactory {
    private static let lock = NSLock()
    private static var cache: [String: NSImage] = [:]
    private static var base: NSImage?
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func baseIcon() -> NSImage {
        lock.lock(); defer { lock.unlock() }
        if let base { return base }
        let icon: NSImage
        if let app = Paths.claudeApp {
            icon = NSWorkspace.shared.icon(forFile: app.path)
        } else {
            icon = NSWorkspace.shared.icon(for: .application)
        }
        base = icon
        return icon
    }

    static func icon(for color: ProfileColor, size: CGFloat = 512) -> NSImage {
        cached("\(color.rawValue)-\(Int(size))") { render(color: color, size: size) }
    }

    /// Small icon for menu items (NSMenu draws images at their own size).
    static func menuIcon(for color: ProfileColor) -> NSImage {
        cached("menu-\(color.rawValue)") {
            let big = icon(for: color, size: 64)
            return NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
                big.draw(in: rect)
                return true
            }
        }
    }

    private static func cached(_ key: String, _ make: () -> NSImage) -> NSImage {
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let image = make()
        lock.lock()
        cache[key] = image
        lock.unlock()
        return image
    }

    private static func render(color: ProfileColor, size: CGFloat) -> NSImage {
        let source = baseIcon()
        var rect = NSRect(x: 0, y: 0, width: size, height: size)
        guard let cg = source.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return source }
        let adjust = color.adjustments
        if color.hue == 0 && adjust.saturation == 1 && adjust.brightness == 0 {
            return NSImage(cgImage: cg, size: NSSize(width: size, height: size))
        }
        var image = CIImage(cgImage: cg)
        let extent = image.extent
        if color.hue != 0, let hue = CIFilter(name: "CIHueAdjust") {
            hue.setValue(image, forKey: kCIInputImageKey)
            hue.setValue(color.hue * .pi / 180, forKey: kCIInputAngleKey)
            image = hue.outputImage ?? image
        }
        if adjust.saturation != 1 || adjust.brightness != 0, let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(image, forKey: kCIInputImageKey)
            controls.setValue(adjust.saturation, forKey: kCIInputSaturationKey)
            controls.setValue(adjust.brightness, forKey: kCIInputBrightnessKey)
            image = controls.outputImage ?? image
        }
        guard let tinted = context.createCGImage(image, from: extent) else { return source }
        return NSImage(cgImage: tinted, size: NSSize(width: size, height: size))
    }

    /// Finder custom icon on a bundle. It is metadata (an `Icon\r` file plus a
    /// flag), so the clone keeps Anthropic's valid signature and Keychain keeps
    /// trusting it. Orange removes the custom icon: that is Claude's own.
    @discardableResult
    static func apply(_ color: ProfileColor, to bundle: URL) -> Bool {
        let image: NSImage? = color == .orange ? nil : icon(for: color, size: 1024)
        return NSWorkspace.shared.setIcon(image, forFile: bundle.path, options: [])
    }

    static func hasCustomIcon(_ bundle: URL) -> Bool {
        FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Icon\r").path)
    }
}
