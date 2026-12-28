import AppKit
import Darwin
import Shared

struct SetupError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

let files = FileManager.default

func run(_ program: String, _ arguments: [String]) throws {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: program)
    command.arguments = arguments
    try command.run()
    command.waitUntilExit()
    guard command.terminationStatus == 0 else {
        throw SetupError("\(program) exited with status \(command.terminationStatus).")
    }
}

func appPlist(_ app: URL) -> [String: Any] {
    guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return [:] }
    return plist as? [String: Any] ?? [:]
}

func stopApp(_ id: String, at url: URL) throws {
    let path = url.resolvingSymlinksInPath().path
    for app in NSWorkspace.shared.runningApplications
    where app.bundleIdentifier == id && app.bundleURL?.resolvingSymlinksInPath().path == path && !app.isTerminated {
        let pid = app.processIdentifier
        let finished = DispatchSemaphore(value: 0)
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        exit.setEventHandler { finished.signal() }
        exit.resume()
        defer { exit.cancel() }

        if kill(pid, SIGTERM) != 0 {
            if errno == ESRCH { continue }
            throw SetupError("Could not quit (url.lastPathComponent).")
        }
        guard finished.wait(timeout: .now() + .seconds(2)) == .success else {
            throw SetupError("Timed out quitting (url.lastPathComponent). Run setup again after it quits.")
        }
    }
}

func makeIcon(_ profile: Profile, at destination: URL, staging: URL) throws {
    let iconset = staging.appendingPathComponent("Profile.iconset", isDirectory: true)
    try files.createDirectory(at: iconset, withIntermediateDirectories: false)
    let hue = Double(profile.directory.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360
    let letters = profile.name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
    let monogram = letters.isEmpty ? "C" : String(String(letters).uppercased().prefix(2))
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw SetupError("Could not draw the icon for \(profile.name).")
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            let side = CGFloat(pixels)
            let bounds = NSRect(x: 0, y: 0, width: side, height: side)
            NSColor.clear.setFill()
            bounds.fill(using: .copy)
            let icon = NSBezierPath(roundedRect: bounds.insetBy(dx: side * 0.06, dy: side * 0.06),
                                    xRadius: side * 0.21, yRadius: side * 0.21)
            let shade = NSColor(hue: hue, saturation: 0.58, brightness: 0.74, alpha: 1)
            let light = NSColor(hue: hue, saturation: 0.52, brightness: 0.88, alpha: 1)
            NSGradient(starting: light, ending: shade)?.draw(in: icon, angle: -90)
            let text = NSAttributedString(string: monogram, attributes: [
                .font: NSFont.systemFont(ofSize: side * 0.42, weight: .semibold),
                .foregroundColor: NSColor.white,
            ])
            let measure = text.size()
            text.draw(at: NSPoint(x: (side - measure.width) / 2, y: (side - measure.height) / 2))
            NSGraphicsContext.restoreGraphicsState()
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw SetupError("Could not encode the icon for \(profile.name).")
            }
            let suffix = scale == 2 ? "@2x" : ""
            try png.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
        }
    }
    try run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", destination.path])
}

func installApp(at destination: URL, executable: URL, identifier: String, name: String,
                installation: Installation, profile: Profile? = nil, update: Bool = false) throws {
    if files.fileExists(atPath: destination.path) {
        let installed = appPlist(destination)
        guard installed["CFBundleIdentifier"] as? String == identifier else {
            throw SetupError("An unrelated item already exists at \(destination.path).")
        }
        if !update && installed["CFBundleDisplayName"] as? String == name { return }
    }

    let parent = destination.deletingLastPathComponent()
    let staging = parent.appendingPathComponent(".setup-" + UUID().uuidString, isDirectory: true)
    let app = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
    try files.createDirectory(at: macOS, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: staging) }

    let binary = macOS.appendingPathComponent(executable.lastPathComponent)
    try files.copyItem(at: executable, to: binary)
    var plist: [String: Any] = [
        "CFBundleIdentifier": identifier,
        "CFBundleName": name,
        "CFBundleDisplayName": name,
        "CFBundleExecutable": binary.lastPathComponent,
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1",
        "LSMinimumSystemVersion": "13.0",
        "LSUIElement": true,
        "DockSwitcherDemo": installation.demo,
    ]
    if let profile {
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try files.createDirectory(at: resources, withIntermediateDirectories: false)
        try makeIcon(profile, at: resources.appendingPathComponent("Profile.icns"), staging: staging)
        plist["CFBundleIconFile"] = "Profile"
        plist["DockSwitcherProfile"] = profile.directory
    }
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appendingPathComponent("Info.plist"))
    try run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", identifier, app.path])

    if files.fileExists(atPath: destination.path) {
        try stopApp(identifier, at: destination)
        _ = try files.replaceItemAt(destination, withItemAt: app, options: .usingNewMetadataOnly)
    } else {
        try files.moveItem(at: app, to: destination)
    }
}

struct DockProfile {
    let profile: Profile
    let app: URL
    let identifier: String
}

func updateDock(_ selected: [DockProfile], prefix: String, pin: Bool) throws {
    let domain = "com.apple.dock" as CFString
    let key = "persistent-apps" as CFString
    for _ in 0..<3 {
        CFPreferencesAppSynchronize(domain)
        guard let current = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] else {
            if pin && !selected.isEmpty {
                print("The Dock has no saved pin list yet. Drag the selected launchers from Finder into the Dock.")
            }
            return
        }
        let result = dockTiles(current, selected: selected, prefix: prefix, pin: pin)
        guard !(current as NSArray).isEqual(result as NSArray) else { return }
        CFPreferencesSetAppValue(key, result as CFArray, domain)
        guard CFPreferencesAppSynchronize(domain) else { throw SetupError("macOS did not save the Dock changes.") }
        try restartDock()
    }
    CFPreferencesAppSynchronize(domain)
    if let current = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]],
       (current as NSArray).isEqual(dockTiles(current, selected: selected, prefix: prefix, pin: pin) as NSArray) {
        return
    }
    throw SetupError("The Dock did not keep the new pins. Click Apply to Dock again.")
}

private func restartDock() throws {
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
    // Dock can save its old pins during shutdown. Wait for it to exit before verifying the write.
    let finished = DispatchSemaphore(value: 0)
    let exit = DispatchSource.makeProcessSource(identifier: dock.processIdentifier, eventMask: .exit, queue: .global())
    exit.setEventHandler { finished.signal() }
    exit.resume()
    defer { exit.cancel() }
    if kill(dock.processIdentifier, SIGTERM) != 0 {
        if errno == ESRCH { return }
        throw SetupError("macOS did not reload the Dock.")
    }
    guard finished.wait(timeout: .now() + .seconds(2)) == .success else {
        throw SetupError("The Dock is still reloading. Try again in a moment.")
    }
}

private func dockTiles(_ current: [[String: Any]], selected: [DockProfile], prefix: String, pin: Bool) -> [[String: Any]] {
    var remaining = Dictionary(uniqueKeysWithValues: selected.map { ($0.identifier, $0) })
    var result: [[String: Any]] = []

    for tile in current {
        guard let data = tile["tile-data"] as? [String: Any],
              let id = data["bundle-identifier"] as? String,
              id.hasPrefix(prefix + ".profile.") else {
            result.append(tile)
            continue
        }
        guard let desired = remaining.removeValue(forKey: id) else { continue }
        let url = (data["file-data"] as? [String: Any])?["_CFURLString"] as? String
        if url.flatMap(URL.init(string:))?.path == desired.app.path, data["file-label"] as? String == desired.profile.name {
            result.append(tile)
        } else {
            result.append(dockTile(desired, guid: tile["GUID"] as? Int))
        }
    }
    if pin {
        result += selected.filter { remaining[$0.identifier] != nil }.map { dockTile($0) }
    }
    return result
}

private func dockTile(_ desired: DockProfile, guid: Int? = nil) -> [String: Any] {
    [
        "GUID": guid ?? Int.random(in: 1...Int(Int32.max)),
        "tile-type": "file-tile",
        "tile-data": [
            "bundle-identifier": desired.identifier,
            "file-label": desired.profile.name,
            "file-type": 41,
            "file-data": [
                "_CFURLString": desired.app.absoluteString,
                "_CFURLStringType": 15,
            ],
        ],
    ]
}
