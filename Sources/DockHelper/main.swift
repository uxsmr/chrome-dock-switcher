import AppKit
import ApplicationServices
import Darwin
import Shared

final class DockHelper: NSObject, NSApplicationDelegate {
    private let installation = Installation.current
    private var listener: DispatchSourceRead?
    private var reader: Int32 = -1
    private var lock: Int32 = -1
    private var buffered = Data()
    private var cachedWindows: [String: AXUIElement] = [:]
    private var chromePID: pid_t?
    private var requested = 0
    private var launching: [String: TimeInterval] = [:]
    private var offeredPermission = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let lockURL = installation.support.appendingPathComponent("helper.lock")
        lock = lockURL.path.withCString { open($0, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600) }
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            NSApp.terminate(nil)
            return
        }
        let pipeURL = installation.pipe
        let madePipe = pipeURL.path.withCString { mkfifo($0, 0o600) == 0 || errno == EEXIST }
        guard madePipe else { exit(EXIT_FAILURE) }
        reader = openPipe(pipeURL, flags: O_RDWR)
        guard reader >= 0 else { exit(EXIT_FAILURE) }

        let source = DispatchSource.makeReadSource(fileDescriptor: reader, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        listener = source
        source.resume()
    }

    private func receive() {
        var bytes = [UInt8](repeating: 0, count: 512)
        let count = read(reader, &bytes, bytes.count)
        guard count > 0 else { return }
        buffered.append(contentsOf: bytes.prefix(count))
        while let end = buffered.firstIndex(of: 10) {
            let key = String(decoding: buffered[..<end], as: UTF8.self)
            buffered.removeSubrange(...end)
            guard Profile.isDirectoryID(key) else { continue }
            requested += 1
            switchProfile(key, request: requested)
        }
        if buffered.count > 512 { buffered.removeAll() }
    }

    private func switchProfile(_ key: String, request: Int) {
        guard let config = try? installation.readConfiguration(),
              let profile = config.profiles.first(where: { $0.directory == key }) else { return }
        guard AXIsProcessTrusted() else {
            showPermission()
            return
        }

        offeredPermission = false
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome")
            .filter { !$0.isTerminated }
        guard !instances.isEmpty else {
            launch(profile)
            return
        }
        guard instances.count == 1, let chrome = instances.first else {
            Self.log("Close the extra Chrome instances before switching profiles.")
            return
        }

        if chromePID != chrome.processIdentifier {
            cachedWindows.removeAll()
            chromePID = nil
            guard matchesInstallation(chrome) else {
                Self.log("Chrome is running with a different data directory. Close it before using this installation.")
                return
            }
            chromePID = chrome.processIdentifier
        }
        let app = AXUIElementCreateApplication(chrome.processIdentifier)
        if !chrome.isActive {
            remember(windows(of: app).map { ($0, title(of: $0)) }, in: config)
            chrome.activate()
            // Give macOS an opportunity to activate Chrome before raising a specific window.
            if !chrome.isActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(90)) { [weak self] in
                    self?.focus(profile, in: config, app: app, request: request, attempts: 5)
                }
                return
            }
        }
        focus(profile, in: config, app: app, request: request, attempts: 5)
    }

    private func focus(_ profile: Profile, in config: Configuration, app: AXUIElement, request: Int, attempts: Int) {
        guard request == requested else { return }
        let visible = windows(of: app).map { ($0, title(of: $0)) }
        remember(visible, in: config)
        let target = visible.first { matches($0.1, profile, in: config) }?.0
            ?? cachedWindows[profile.directory].flatMap { matches(title(of: $0), profile, in: config) ? $0 : nil }
        if let target {
            if raise(target) {
                launching.removeValue(forKey: profile.directory)
            } else if attempts > 0 {
                retry(profile, in: config, app: app, request: request, attempts: attempts)
            }
        } else if visible.isEmpty && attempts > 0 {
            retry(profile, in: config, app: app, request: request, attempts: attempts)
        } else {
            launch(profile)
        }
    }

    private func retry(_ profile: Profile, in config: Configuration, app: AXUIElement, request: Int, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60)) { [weak self] in
            self?.focus(profile, in: config, app: app, request: request, attempts: attempts - 1)
        }
    }

    private func remember(_ visible: [(AXUIElement, String)], in config: Configuration) {
        for profile in config.profiles {
            if let window = visible.first(where: { matches($0.1, profile, in: config) }) {
                cachedWindows[profile.directory] = window.0
            }
        }
    }

    private func windows(of app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private func title(of window: AXUIElement) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success else { return "" }
        return value as? String ?? ""
    }

    private func matches(_ title: String, _ profile: Profile, in config: Configuration) -> Bool {
        let marker = " - Google Chrome - "
        if let range = title.range(of: marker, options: .backwards) {
            let label = title[range.upperBound...]
            return label == profile.name || label.hasSuffix(" (" + profile.name + ")")
        }
        return config.knownProfileCount == 1 && title.hasSuffix(" - Google Chrome")
    }

    private func raise(_ window: AXUIElement) -> Bool {
        var minimized: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
        if (minimized as? Bool) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    private func matchesInstallation(_ chrome: NSRunningApplication) -> Bool {
        let ps = Process()
        let output = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-ww", "-p", String(chrome.processIdentifier), "-o", "command="]
        ps.standardOutput = output
        guard (try? ps.run()) != nil else { return false }
        let command = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ps.waitUntilExit()
        guard ps.terminationStatus == 0 else { return false }
        if !installation.demo { return !command.contains("--user-data-dir=") && !command.contains("--user-data-dir ") }
        let demoPath = installation.chromeData.resolvingSymlinksInPath().path
        let marker = "--user-data-dir=" + demoPath
        return command.contains("--use-mock-keychain") &&
            (command.contains(marker + " ") || command.trimmingCharacters(in: .newlines).hasSuffix(marker))
    }

    private func launch(_ profile: Profile) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = launching[profile.directory], now - last < 3 { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var arguments = ["-n", "-a", installation.chrome.path, "--args"]
        if installation.demo {
            arguments += ["--use-mock-keychain", "--no-first-run", "--no-default-browser-check",
                          "--user-data-dir=" + installation.chromeData.resolvingSymlinksInPath().path]
        }
        arguments.append("--profile-directory=" + profile.directory)
        process.arguments = arguments
        do {
            try process.run()
            launching[profile.directory] = now
        } catch {
            Self.log(error.localizedDescription)
        }
    }

    private func showPermission() {
        guard !offeredPermission else { return }
        offeredPermission = true
        let alert = NSAlert()
        alert.messageText = "Allow \(installation.name) in Accessibility"
        alert.informativeText = "Open System Settings, add the helper from ~/Applications, and turn it on. Then click a profile icon again."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func log(_ message: String) { NSLog("%@", message) }
}

let helper = DockHelper()
NSApplication.shared.delegate = helper
NSApplication.shared.run()
