import AppKit
import Darwin

/// Updates only the requested Chrome Dock tiles, preserving the rest of the user's Dock.
@MainActor
enum DockPins {
    private static let domain = "com.apple.dock" as CFString
    private static let key = "persistent-apps" as CFString
    private static let reloadPending = "DockReloadPending"

    static func update(adding launchers: [URL], removing formerLaunchers: [String: URL], imageChanged: Bool) throws {
        let pins = try launchers.map { url -> Pin in
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let id = info["CFBundleIdentifier"] as? String, id.hasPrefix(Launchers.idPrefix) else {
                throw ChromeDockError("Can’t pin \(url.lastPathComponent) because it isn’t a Chrome Dock launcher.")
            }
            return Pin(id: id, url: url, label: url.deletingPathExtension().lastPathComponent)
        }
        let removed = formerLaunchers.filter { $0.key.hasPrefix(Launchers.idPrefix) }

        // Keep the reload pending if an apply fails after the bundle changes.
        let defaults = UserDefaults.standard
        if imageChanged { defaults.set(true, forKey: reloadPending) }
        // Dock may write its previous pins while quitting. Read them again after it
        // exits, then retry against the current list if it overwrote the change.
        for _ in 0..<3 {
            let current = try readTiles()
            let updated = merge(current, pins: pins, removing: removed)
            if (current as NSArray).isEqual(updated as NSArray) {
                guard defaults.bool(forKey: reloadPending) else { return }
            } else {
                defaults.set(true, forKey: reloadPending)
                CFPreferencesSetAppValue(key, updated as CFArray, domain)
                guard CFPreferencesAppSynchronize(domain) else {
                    throw ChromeDockError("macOS couldn’t save the Dock icons.")
                }
            }
            try reload()
            defaults.removeObject(forKey: reloadPending)
        }
        let current = try readTiles()
        guard (current as NSArray).isEqual(merge(current, pins: pins, removing: removed) as NSArray) else {
            throw ChromeDockError("The Dock didn’t keep the new icons. Click Update Dock Icons again.")
        }
    }

    private struct Pin {
        let id: String
        let url: URL
        let label: String

        func tile(guid: Int? = nil) -> [String: Any] {
            [
                "GUID": guid ?? Int.random(in: 1...Int(Int32.max)),
                "tile-type": "file-tile",
                "tile-data": [
                    "bundle-identifier": id,
                    "file-label": label,
                    "file-type": 41,
                    "file-data": ["_CFURLString": url.absoluteString, "_CFURLStringType": 15],
                ],
            ]
        }
    }

    private static func readTiles() throws -> [[String: Any]] {
        CFPreferencesAppSynchronize(domain)
        guard let tiles = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] else {
            throw ChromeDockError("macOS hasn’t saved a Dock icon list. Use Show in Finder to find the launchers.")
        }
        return tiles
    }

    private static func merge(_ tiles: [[String: Any]], pins: [Pin], removing removed: [String: URL]) -> [[String: Any]] {
        var remaining = Set(pins.map(\.id))
        let byID = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let removedPaths = Set(removed.values.map(\.path))
        let retained = tiles.compactMap { tile -> [String: Any]? in
            guard let data = tile["tile-data"] as? [String: Any] else { return tile }
            // Finder-created pins sometimes have only a file URL until the Dock reads the bundle.
            let filePath = (data["file-data"] as? [String: Any])?["_CFURLString"] as? String
            let fileURL = filePath.flatMap(URL.init(string:))
            let id = data["bundle-identifier"] as? String
                ?? fileURL.flatMap { Launchers.bundleID(at: $0) }
            guard let id else {
                if let path = fileURL?.path, removedPaths.contains(path) { return nil }
                return tile
            }
            if let pin = byID[id] {
                guard remaining.remove(id) != nil else { return nil }
                if fileURL?.resolvingSymlinksInPath().path == pin.url.resolvingSymlinksInPath().path { return tile }
                return pin.tile(guid: tile["GUID"] as? Int)
            }
            if removed[id] != nil { return nil }
            if id.hasPrefix(Launchers.idPrefix), let fileURL, fileURL.isFileURL,
               fileURL.deletingLastPathComponent().resolvingSymlinksInPath().path == Launchers.directory.resolvingSymlinksInPath().path {
                // A previous attempt can remove the bundle before the Dock accepts the pin update.
                let currentID = Launchers.bundleID(at: fileURL)
                if !FileManager.default.fileExists(atPath: fileURL.path) { return nil }
                if let currentID, currentID.hasPrefix(Launchers.idPrefix), currentID != id { return nil }
            }
            return tile
        }
        return retained + pins.compactMap { remaining.remove($0.id) != nil ? $0.tile() : nil }
    }

    private static func reload() throws {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let stopped = DispatchSemaphore(value: 0)
        let event = DispatchSource.makeProcessSource(identifier: dock.processIdentifier, eventMask: .exit, queue: .global())
        event.setEventHandler { stopped.signal() }
        event.resume()
        defer { event.cancel() }
        if kill(dock.processIdentifier, SIGTERM) != 0 {
            if errno == ESRCH { return }
            throw ChromeDockError("macOS couldn’t reload the Dock.")
        }
        guard stopped.wait(timeout: .now() + .seconds(2)) == .success else {
            throw ChromeDockError("The Dock is still reloading. Try Update Dock Icons again in a moment.")
        }
    }
}
