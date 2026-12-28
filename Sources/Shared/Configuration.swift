import Foundation
import Darwin

public struct Profile: Codable, Equatable {
    public let directory: String
    public let name: String

    public init(directory: String, name: String) {
        self.directory = directory
        self.name = name
    }

    public var slug: String {
        directory.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    public static func isDirectoryID(_ value: String) -> Bool {
        value == "Default" || value.range(of: #"^Profile [1-9][0-9]*$"#, options: .regularExpression) != nil
    }
}

public struct ProfileInventory: Codable {
    public let profiles: [Profile]
    public let selected: Set<String>

    public init(profiles: [Profile], selected: Set<String>) {
        self.profiles = profiles
        self.selected = selected
    }
}

public struct Configuration: Codable {
    public let profiles: [Profile]
    public let knownProfileCount: Int

    public init(profiles: [Profile], knownProfileCount: Int) {
        self.profiles = profiles
        self.knownProfileCount = knownProfileCount
    }
}

public struct Installation {
    public let demo: Bool
    public init(demo: Bool) { self.demo = demo }

    public static var current: Installation {
        Installation(demo: Bundle.main.object(forInfoDictionaryKey: "DockSwitcherDemo") as? Bool == true)
    }

    public var name: String { demo ? "Chrome Dock Switcher Demo" : "Chrome Dock Switcher" }
    public var bundlePrefix: String { "io.github.uxsmr.chromedockswitcher" + (demo ? ".demo" : ".main") }
    public var apps: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true) }
    public var helper: URL { apps.appendingPathComponent(name + ".app", isDirectory: true) }
    public var assistants: URL { apps.appendingPathComponent(demo ? "Chrome Dock Demo Profiles" : "Chrome Dock Profiles", isDirectory: true) }
    public var support: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            .appendingPathComponent(name, isDirectory: true)
    }
    public var config: URL { support.appendingPathComponent("profiles.json") }
    public var pipe: URL { support.appendingPathComponent("switch.pipe") }
    public var chrome: URL { URL(fileURLWithPath: "/Applications/Google Chrome.app", isDirectory: true) }
    public var chromeData: URL {
        if demo { return support.appendingPathComponent("Demo Chrome Data", isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
    }

    public func readConfiguration() throws -> Configuration {
        try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: config))
    }
}

public func openPipe(_ url: URL, flags: Int32) -> Int32 {
    let descriptor = url.path.withCString { open($0, flags | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW) }
    guard descriptor >= 0 else { return -1 }
    var info = stat()
    guard fstat(descriptor, &info) == 0,
          (info.st_mode & S_IFMT) == S_IFIFO,
          info.st_uid == getuid(),
          info.st_mode & 0o077 == 0 else {
        close(descriptor)
        return -1
    }
    return descriptor
}

public func sendProfile(_ key: String, to installation: Installation) -> Bool {
    guard Profile.isDirectoryID(key) else { return false }
    let descriptor = openPipe(installation.pipe, flags: O_WRONLY)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    let payload = Array((key + "\n").utf8)
    return payload.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) } == payload.count
}
