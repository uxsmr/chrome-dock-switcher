import AppKit
import Darwin
import Shared

let usage = """
Usage: ./setup.sh [--demo] [--list | --profiles "Default,Profile 2" | --uninstall]
                  [--manual "Default=Work"] [--no-pin] [--update]

With no selection option, setup lists Chrome profiles and asks which ones to pin.
  --list         Show available profiles and current selections.
  --profiles     Set the complete selection by Chrome directory ID, comma-separated.
                 Use "all" or "none" to select all or remove every profile icon.
  --manual       Define a profile as directory=name without reading Chrome's profile list.
                 Repeat this for every profile to offer in this run.
  --no-pin       Create launchers in Finder without adding new Dock pins.
  --update       Rebuild the installed apps using the current source.
  --uninstall    Remove the helper, launchers, and managed Dock pins.
  --demo         Use separate Work and Personal Chrome profiles and a mock Keychain.
"""

struct Options {
    var demo = false
    var list = false
    var listJSON = false
    var inventoryFromInput = false
    var pin = true
    var uninstall = false
    var update = false
    var selection: String?
    var manual: [Profile] = []

    init(_ arguments: [String]) throws {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--demo": demo = true
            case "--list": list = true
            case "--list-json": listJSON = true
            case "--inventory-stdin": inventoryFromInput = true
            case "--no-pin": pin = false
            case "--uninstall": uninstall = true
            case "--update": update = true
            case "--help", "-h": print(usage); exit(0)
            case "--profiles", "--manual":
                guard index < arguments.count else { throw SetupError("Missing value for \(argument).") }
                let value = arguments[index]
                index += 1
                if argument == "--profiles" {
                    selection = value
                } else {
                    let parts = value.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2, Profile.isDirectoryID(parts[0]), !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw SetupError("Use --manual 'Profile 1=Work' or --manual 'Default=Work'.")
                    }
                    manual.append(Profile(directory: parts[0], name: parts[1]))
                }
            default:
                throw SetupError("Unknown argument \(argument). Use --help for options.")
            }
        }
        guard !demo || manual.isEmpty else { throw SetupError("The demo supplies its own profiles.") }
        guard !inventoryFromInput || (!demo && manual.isEmpty) else {
            throw SetupError("Choose only one source for the profile list.")
        }
    }
}

func inventory(at installation: Installation, manual: [Profile]) throws -> [Profile] {
    if !manual.isEmpty {
        guard Set(manual.map(\.directory)).count == manual.count else {
            throw SetupError("Each --manual profile must have a different directory ID.")
        }
        return manual
    }
    let localState = installation.chromeData.appendingPathComponent("Local State")
    if installation.demo, !files.fileExists(atPath: localState.path) {
        try files.createDirectory(at: installation.chromeData, withIntermediateDirectories: true)
        let fixture = ["profile": ["info_cache": ["Default": ["name": "Work"], "Profile 1": ["name": "Personal"]]]]
        try JSONSerialization.data(withJSONObject: fixture).write(to: localState, options: .atomic)
    }
    do {
        return try ChromeProfileIndex.read(from: localState)
    } catch ChromeProfileIndexError.blocked {
        throw SetupError("macOS blocked access to Chrome’s profile list. Open Chrome Dock Setup to grant Chrome access, or use --manual.")
    }
}

func inventoryFromInput() throws -> [Profile] {
    let profiles = try JSONDecoder().decode([Profile].self, from: FileHandle.standardInput.readDataToEndOfFile())
    guard profiles.allSatisfy({ Profile.isDirectoryID($0.directory) && !$0.name.isEmpty }),
          Set(profiles.map(\.directory)).count == profiles.count else {
        throw SetupError("The supplied Chrome profile list is invalid.")
    }
    return profiles
}

func show(_ profiles: [Profile], selected: Set<String>) {
    print("Chrome profiles")
    for (number, item) in profiles.enumerated() {
        let marker = selected.contains(item.directory) ? "x" : " "
        print("  [\(marker)] \(number + 1). \(item.name)  (\(item.directory))")
    }
}

func select(from profiles: [Profile], prior: Set<String>, option: String?) throws -> [Profile]? {
    let desired: String
    if let option {
        desired = option
    } else {
        show(profiles, selected: prior)
        print("Enter numbers for every profile you want in the Dock, separated by commas or spaces.")
        print("Type all, none, or press Return to leave the selection unchanged.")
        guard let line = readLine(), !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if line != "all", line != "none" {
            let indices = line.split { $0 == "," || $0.isWhitespace }
            let ids = try indices.map { index -> String in
                guard let number = Int(index), number > 0, number <= profiles.count else {
                    throw SetupError("Choose only the numbers shown in the profile list.")
                }
                return profiles[number - 1].directory
            }
            desired = ids.joined(separator: ",")
        } else {
            desired = line
        }
    }

    if desired == "all" { return profiles }
    if desired == "none" { return [] }
    let ids = Set(desired.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    let selected = profiles.filter { ids.contains($0.directory) }
    guard !ids.isEmpty && selected.count == ids.count else {
        throw SetupError("A selected profile was not found. Use --list to check the available directory IDs.")
    }
    return selected
}

func appStem(for profile: Profile) -> String {
    let safeName = profile.name.map { character in
        let isControl = character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        return isControl || character == "/" || character == ":" ? "-" : character
    }
    return String(safeName.prefix(64))
}

func removeUnused(in installation: Installation, keeping selected: [DockProfile]) throws {
    guard files.fileExists(atPath: installation.assistants.path) else { return }
    let keep = Set(selected.map { $0.app.path })
    for app in try files.contentsOfDirectory(at: installation.assistants, includingPropertiesForKeys: nil)
    where app.pathExtension == "app" && !keep.contains(app.path) {
        guard let id = appPlist(app)["CFBundleIdentifier"] as? String,
              id.hasPrefix(installation.bundlePrefix + ".profile.") else { continue }
        try stopApp(id, at: app)
        try files.removeItem(at: app)
    }
}

func uninstall(_ installation: Installation) throws {
    try updateDock([], prefix: installation.bundlePrefix, pin: false)
    try removeUnused(in: installation, keeping: [])
    let helperID = installation.bundlePrefix + ".helper"
    if appPlist(installation.helper)["CFBundleIdentifier"] as? String == helperID {
        try stopApp(helperID, at: installation.helper)
        try files.removeItem(at: installation.helper)
    }
    if files.fileExists(atPath: installation.config.path) {
        try files.removeItem(at: installation.config)
    }
    print("Removed \(installation.name) and its Dock pins.")
}

func setup(_ options: Options) throws {
    let installation = Installation(demo: options.demo)
    if options.uninstall {
        try uninstall(installation)
        return
    }

    let profiles = try options.inventoryFromInput ? inventoryFromInput() : inventory(at: installation, manual: options.manual)
    guard !profiles.isEmpty else { throw SetupError("No Chrome profiles found.") }
    let prior = Set((try? installation.readConfiguration().profiles.map(\.directory)) ?? [])
    if options.listJSON {
        let listing = ProfileInventory(profiles: profiles, selected: prior)
        print(String(decoding: try JSONEncoder().encode(listing), as: UTF8.self))
        return
    }
    if options.list {
        show(profiles, selected: prior)
        return
    }
    let selected: [Profile]
    if let requested = try select(from: profiles, prior: prior, option: options.selection) {
        selected = requested
    } else if options.update {
        selected = profiles.filter { prior.contains($0.directory) }
    } else {
        print("Selection unchanged.")
        return
    }

    for profile in selected {
        let name = profile.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let matches = profiles.filter { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == name }
        guard matches.count == 1 else {
            throw SetupError("More than one Chrome profile is called \(profile.name). Rename one of them in Chrome before pinning it.")
        }
    }

    guard files.fileExists(atPath: installation.chrome.path) else {
        throw SetupError("Install Google Chrome in /Applications before running setup.")
    }
    let binaryDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    try files.createDirectory(at: installation.apps, withIntermediateDirectories: true)
    try files.createDirectory(at: installation.support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: installation.support.path)
    let helperID = installation.bundlePrefix + ".helper"
    let stems = Dictionary(grouping: profiles) { appStem(for: $0).precomposedStringWithCanonicalMapping.lowercased() }
    let pins = selected.map { profile in
        let stem = appStem(for: profile)
        let collisions = stems[stem.precomposedStringWithCanonicalMapping.lowercased()]?.count ?? 0
        let filename = stem + (collisions > 1 ? " (" + profile.directory + ")" : "") + ".app"
        return DockProfile(profile: profile, app: installation.assistants.appendingPathComponent(filename, isDirectory: true),
                           identifier: installation.bundlePrefix + ".profile." + profile.slug)
    }
    if !pins.isEmpty {
        try files.createDirectory(at: installation.assistants, withIntermediateDirectories: true)
        try installApp(at: installation.helper, executable: binaryDir.appendingPathComponent("DockHelper"),
                       identifier: helperID, name: installation.name, installation: installation, update: options.update)
        for pin in pins {
            try installApp(at: pin.app, executable: binaryDir.appendingPathComponent("DockLauncher"), identifier: pin.identifier,
                           name: pin.profile.name, installation: installation, profile: pin.profile, update: options.update)
        }
    }

    let config = Configuration(profiles: selected, knownProfileCount: options.manual.isEmpty ? profiles.count : 0)
    try JSONEncoder().encode(config).write(to: installation.config, options: .atomic)
    try updateDock(pins, prefix: installation.bundlePrefix, pin: options.pin)
    try removeUnused(in: installation, keeping: pins)

    if pins.isEmpty {
        try stopApp(helperID, at: installation.helper)
        print("Removed all profile icons. Run setup again to select profiles.")
        return
    }
    if NSRunningApplication.runningApplications(withBundleIdentifier: helperID).isEmpty {
        try run("/usr/bin/open", ["-gj", installation.helper.path])
    }
    for pin in pins where NSRunningApplication.runningApplications(withBundleIdentifier: pin.identifier).isEmpty {
        try run("/usr/bin/open", ["-gj", pin.app.path, "--args", "--warmup"])
    }

    print("Selected: " + selected.map(\.name).joined(separator: ", "))
    print("Launchers: " + installation.assistants.path)
    print("On first setup, enable \(installation.name) in System Settings → Privacy & Security → Accessibility.")
}

do {
    try setup(Options(Array(CommandLine.arguments.dropFirst())))
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
