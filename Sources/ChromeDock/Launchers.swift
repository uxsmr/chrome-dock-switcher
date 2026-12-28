// Creating and removing the per-profile Dock launchers in ~/Applications.
// A launcher is Chrome Dock's bundled stub binary plus an Info.plist and an icon,
// signed ad-hoc: it needs no permissions, so its signature can change freely.

import AppKit
import CryptoKit
import Darwin
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum Launchers {
    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Chrome Dock Launchers", isDirectory: true)
    static let customIcons = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Chrome Dock/Icons")
    static var idPrefix: String { (Bundle.main.bundleIdentifier ?? ChromeDockBrand.bundleID) + ".launcher." }
    private static let imageDigestKey = "ChromeDockIconDigest"

    /// Installed Chrome Dock launchers by profile name. Only bundles with Chrome Dock's ID
    /// prefix count, so other apps in ~/Applications are never touched.
    static func installed() -> [String: URL] {
        let apps = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var result: [String: URL] = [:]
        for url in apps where url.pathExtension == "app" {
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  (info["CFBundleIdentifier"] as? String)?.hasPrefix(idPrefix) == true,
                  let profile = info[ChromeDockBrand.profileKey] as? String else { continue }
            result[profile] = url
        }
        return result
    }

    static func bundleID(at url: URL) -> String? {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        return info?["CFBundleIdentifier"] as? String
    }

    /// Readable ASCII slug plus a hash of the exact name, so different names
    /// ("A/B" and "A-B", "Work" and "Work!") never share a bundle ID or icon file.
    static func key(_ name: String) -> String {
        let slug = name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        return (slug.isEmpty ? "profile" : slug) + "-" + String(format: "%08x", stableHash(name))
    }

    static func stableHash(_ name: String) -> UInt32 {
        // FNV-1a is stable across launches.
        name.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 }
    }

    static func appURL(for profile: String) -> URL {
        let safe = profile.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return directory.appendingPathComponent("Chrome - \(safe).app", isDirectory: true)
    }

    static func collisionKeys(for profiles: [String]) -> [String] {
        let parent = directory.deletingLastPathComponent()
        let values = try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return profiles.map {
            let filename = appURL(for: $0).lastPathComponent
            return values?.volumeSupportsCaseSensitiveNames == true ? filename : filename.folding(options: .caseInsensitive, locale: nil)
        }
    }

    static func customIconURL(for profile: String) -> URL {
        customIcons.appendingPathComponent("\(key(profile)).png")
    }

    static func overlayPictureURL(for profile: String) -> URL {
        customIcons.appendingPathComponent("\(key(profile))-overlay.png")
    }

    static func create(profile: String, icon: NSImage) throws -> (url: URL, imageChanged: Bool) {
        let target = appURL(for: profile)
        let fm = FileManager.default
        let bundleID = idPrefix + key(profile)
        if fm.fileExists(atPath: target.path), bundleID != Self.bundleID(at: target) {
            throw ChromeDockError("\(target.lastPathComponent) already exists in the launchers folder and wasn't made by Chrome Dock. Rename or remove it first.")
        }
        guard let stub = Bundle.main.url(forResource: "launcher", withExtension: nil) else {
            throw ChromeDockError("The launcher stub is missing from Chrome Dock.app; rebuild Chrome Dock.")
        }

        let staging = directory.appendingPathComponent(".staging-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        let app = staging.appendingPathComponent(target.lastPathComponent)
        let contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try fm.copyItem(at: stub, to: contents.appendingPathComponent("MacOS/launcher"))

        let iconPath = "Contents/Resources/AppIcon.icns"
        let digest = try writeICNS(icon, to: app.appendingPathComponent(iconPath))
        let existingInfo = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
        let imageChanged = existingInfo?[imageDigestKey] as? String != digest
            || !fm.fileExists(atPath: target.appendingPathComponent(iconPath).path)

        let info: [String: Any] = [
            "CFBundleExecutable": "launcher",
            "CFBundleIdentifier": bundleID,
            "CFBundleName": "Chrome - \(profile)",
            "CFBundleDisplayName": "Chrome - \(profile)",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundleIconFile": "AppIcon",
            "LSMinimumSystemVersion": "13.0",
            "LSUIElement": true,
            ChromeDockBrand.profileKey: profile,
            imageDigestKey: digest,
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))

        // The icon is in place before signing, so the signature covers it.
        try run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", bundleID, app.path])
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])

        if fm.fileExists(atPath: target.path) {
            guard bundleID == Self.bundleID(at: target) else {
                throw ChromeDockError("\(target.lastPathComponent) changed during the update. Try Update Dock Icons again.")
            }
            // Same-volume exchange keeps the old launcher intact if replacement fails.
            guard renameatx_np(AT_FDCWD, app.path, AT_FDCWD, target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try fm.moveItem(at: app, to: target)
        }
        LSRegisterURL(target as CFURL, true)
        log("Created \(target.path)")
        return (target, imageChanged)
    }

    static func remove(_ url: URL) throws {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard parent.path == directory.resolvingSymlinksInPath().path,
              url.pathExtension == "app",
              let id = bundleID(at: url), id.hasPrefix(idPrefix)
        else { throw ChromeDockError("\(url.path) is not a Chrome Dock launcher.") }
        try FileManager.default.removeItem(at: url)
        log("Removed \(url.path)")
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ChromeDockError("\(tool) \(arguments.first ?? "") failed: \(text)")
        }
    }

    private static func writeICNS(_ image: NSImage, to url: URL) throws -> String {
        let sizes = [16, 32, 64, 128, 256, 512, 1024]
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.icns.identifier as CFString,
                                                                sizes.count, nil) else {
            throw ChromeDockError("Can't write icon file.")
        }
        // ImageIO's container bytes can vary for the same icon.
        var digest = SHA256()
        for px in sizes {
            guard let cg = Icons.bitmap(image, px: px), let pixels = cg.dataProvider?.data else {
                throw ChromeDockError("Can't render the \(px)-pixel icon.")
            }
            digest.update(data: pixels as Data)
            CGImageDestinationAddImage(destination, cg, nil)
        }
        guard CGImageDestinationFinalize(destination) else { throw ChromeDockError("Can't write icon file.") }
        return digest.finalize().description
    }
}

@MainActor
enum Icons {
    // Typed hex list plus a helper: one long literal-and-closure expression is
    // too slow for the type checker on smaller machines (CI).
    private static let hexColors: [Int] = [0x1E88E5, 0xE53935, 0x43A047, 0xFB8C00, 0x8E24AA, 0x00897B, 0x6D4C41, 0x3949AB]
    private static let colors: [NSColor] = hexColors.map(color)

    static func automaticColor(for profile: String) -> NSColor {
        colors[Int(Launchers.stableHash(profile) % UInt32(colors.count))]
    }

    static func color(_ hex: Int) -> NSColor {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    static func hex(_ color: NSColor) -> Int? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func channel(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return (channel(rgb.redComponent) << 16) | (channel(rgb.greenComponent) << 8) | channel(rgb.blueComponent)
    }

    static func contrastingText(on color: NSColor) -> NSColor {
        guard let rgb = color.usingColorSpace(.sRGB) else { return .white }
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
        return luminance > 0.179 ? .black : .white
    }

    /// One distinct badge letter per profile: the first letter of the name, else
    /// of a later word ("Alex (example.com)" → E next to "Alex" → A), else any
    /// unused letter of the name.
    static func letters(for names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { name in
            let words = name.uppercased().split { !$0.isLetter && !$0.isNumber }
            let candidates = words.compactMap { $0.first.map(String.init) } + name.uppercased().filter(\.isLetter).map(String.init)
            let letter = candidates.first { !used.contains($0) } ?? candidates.first ?? "?"
            used.insert(letter)
            return letter
        }
    }

    static var chromeIcon: NSImage {
        if let url = Chrome.appURL { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .application)
    }

    enum Overlay { case letter(String), picture(NSImage) }

    /// Apple's icon grid on a 1024 canvas. The Dock shows an icon full size only
    /// when nothing is drawn outside this rounded square; otherwise macOS shrinks
    /// it into a gray box.
    private static let gridOrigin = 100.0, gridSide = 824.0, gridRadius = 185.0

    /// A launcher icon: `base` (Chrome's icon from the user's own install, or the
    /// user's image clipped to the grid) with an optional round overlay placed by
    /// `style`, always inside the grid.
    static func compose(base: NSImage, clipBase: Bool, overlay: Overlay?, accent: NSColor,
                        textColor: NSColor, style: OverlayStyle) -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
            let k = rect.width / 1024
            let grid = NSRect(x: gridOrigin * k, y: gridOrigin * k, width: gridSide * k, height: gridSide * k)
            NSGraphicsContext.saveGraphicsState()
            if clipBase { NSBezierPath(roundedRect: grid, xRadius: gridRadius * k, yRadius: gridRadius * k).addClip() }
            fill(rect, with: base)
            NSGraphicsContext.restoreGraphicsState()
            guard let overlay else { return true }

            let badge = overlayRect(style, in: rect), d = badge.width
            let inner = badge.insetBy(dx: d * 0.07, dy: d * 0.07)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: badge).fill()
            switch overlay {
            case .letter(let letter):
                accent.setFill()
                NSBezierPath(ovalIn: inner).fill()
                drawText(letter, color: textColor, fontSize: d * 0.58, within: inner)
            case .picture(let picture):
                drawCircle(picture, in: inner)
            }
            return true
        }
    }

    static func colorTile(accent: NSColor, overlay: Overlay?) -> NSImage {
        let chrome = chromeIcon
        let textColor = contrastingText(on: accent)
        return NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
            let k = rect.width / 1024
            let grid = NSRect(x: rect.minX + gridOrigin * k, y: rect.minY + gridOrigin * k,
                              width: gridSide * k, height: gridSide * k)
            let tile = NSBezierPath(roundedRect: grid, xRadius: gridRadius * k, yRadius: gridRadius * k)
            accent.setFill()
            tile.fill()

            NSGraphicsContext.saveGraphicsState()
            tile.addClip()
            textColor.withAlphaComponent(0.13).setStroke()
            tile.lineWidth = 12 * k
            tile.stroke()
            NSGraphicsContext.restoreGraphicsState()

            let content = NSRect(x: grid.minX + 108 * k, y: grid.minY + 205 * k,
                                 width: 608 * k, height: 500 * k)
            switch overlay {
            case .letter(let letter):
                drawText(letter, color: textColor, fontSize: 370 * k, within: content)
            case .picture(let picture):
                let circle = NSRect(x: content.midX - 212 * k, y: content.midY - 212 * k,
                                    width: 424 * k, height: 424 * k)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: circle).fill()
                drawCircle(picture, in: circle.insetBy(dx: 13 * k, dy: 13 * k))
            case nil:
                break
            }

            let corner = NSRect(x: grid.maxX - 289 * k, y: grid.minY + 27 * k,
                                width: 262 * k, height: 262 * k)
            chrome.draw(in: corner)
            return true
        }
    }

    private static func drawText(_ string: String, color: NSColor, fontSize: CGFloat, within rect: NSRect) {
        let text = NSMutableAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .heavy),
            .foregroundColor: color,
        ])
        let measured = text.size()
        let scale = min(1, rect.width * 0.88 / measured.width, rect.height / measured.height)
        if scale < 1 {
            text.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize * scale, weight: .heavy),
                              range: NSRange(location: 0, length: text.length))
        }
        let size = text.size()
        text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    private static func drawCircle(_ picture: NSImage, in rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: rect).addClip()
        fill(rect, with: picture)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The overlay's circle on an icon drawn in `canvas`, placed by `style` and
    /// always inside the grid's rounded square.
    static func overlayRect(_ style: OverlayStyle, in canvas: NSRect) -> NSRect {
        let k = canvas.width / 1024
        let grid = NSRect(x: canvas.minX + gridOrigin * k, y: canvas.minY + gridOrigin * k,
                          width: gridSide * k, height: gridSide * k)
        let d = style.size * grid.width, b = d / 2, r = gridRadius * k, margin = 16 * k
        // How far from the grid's edges a circle of radius b sits when it
        // touches the rounded corner (or both edges, once b reaches the radius).
        let inset = (b >= r ? b : r - (r - b) / 2.squareRoot()) + margin
        let x: CGFloat, y: CGFloat
        switch style.position {
        case .center: (x, y) = (grid.midX, grid.midY)
        case .topLeft: (x, y) = (grid.minX + inset, grid.maxY - inset)
        case .topRight: (x, y) = (grid.maxX - inset, grid.maxY - inset)
        case .bottomLeft: (x, y) = (grid.minX + inset, grid.minY + inset)
        case .bottomRight: (x, y) = (grid.maxX - inset, grid.minY + inset)
        }
        return NSRect(x: x - b, y: y - b, width: d, height: d)
    }

    /// Draws `image` to cover `rect`, keeping its aspect ratio (the caller clips).
    private static func fill(_ rect: NSRect, with image: NSImage) {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = max(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        image.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
    }

    static func bitmap(_ image: NSImage, px: Int, cropToFill: Bool = false) -> CGImage? {
        guard let context = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let rect = NSRect(x: 0, y: 0, width: px, height: px)
        if cropToFill {
            context.clip(to: rect)
            fill(rect, with: image)
        } else {
            image.draw(in: rect)
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

/// Where the overlay sits on every launcher icon, and how big it is.
struct OverlayStyle: Equatable {
    enum Position: String, CaseIterable, Identifiable {
        case topLeft, topRight, center, bottomLeft, bottomRight
        var id: String { rawValue }
        var title: String {
            switch self {
            case .topLeft: "Top Left"
            case .topRight: "Top Right"
            case .center: "Center"
            case .bottomLeft: "Bottom Left"
            case .bottomRight: "Bottom Right"
            }
        }
    }

    var position: Position
    /// Diameter as a fraction of the icon's rounded square.
    var size: Double

    static let sizes = 0.2...0.7

    static var saved: OverlayStyle {
        let defaults = UserDefaults.standard
        let size = defaults.object(forKey: "OverlaySize") as? Double ?? 0.42
        return OverlayStyle(position: defaults.string(forKey: "OverlayPosition").flatMap(Position.init) ?? .bottomRight,
                            size: min(max(size, sizes.lowerBound), sizes.upperBound))
    }

    func save() {
        UserDefaults.standard.set(position.rawValue, forKey: "OverlayPosition")
        UserDefaults.standard.set(size, forKey: "OverlaySize")
    }
}
