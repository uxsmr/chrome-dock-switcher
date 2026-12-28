import AppKit
import Darwin
import Shared

final class DockLauncher: NSObject, NSApplicationDelegate {
    private let installation = Installation.current
    private var request = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        if !CommandLine.arguments.contains("--warmup") { switchProfile() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        switchProfile()
        return false
    }

    private func switchProfile() {
        guard let profile = Bundle.main.object(forInfoDictionaryKey: "DockSwitcherProfile") as? String else { return }
        request += 1
        let thisRequest = request
        guard !sendProfile(profile, to: installation) else { return }

        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        NSWorkspace.shared.openApplication(at: installation.helper, configuration: options) { _, error in
            DispatchQueue.main.async {
                guard self.request == thisRequest else { return }
                if let error {
                    self.showError(error.localizedDescription)
                } else {
                    self.waitForHelper(profile: profile, request: thisRequest, deadline: ProcessInfo.processInfo.systemUptime + 3)
                }
            }
        }
    }

    private func waitForHelper(profile: String, request thisRequest: Int, deadline: TimeInterval) {
        guard thisRequest == request, !sendProfile(profile, to: installation) else { return }
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            showError("The helper did not start. Open \(installation.name) in ~/Applications, or rerun setup.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) {
            self.waitForHelper(profile: profile, request: thisRequest, deadline: deadline)
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = installation.name
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

let launcher = DockLauncher()
NSApplication.shared.delegate = launcher
NSApplication.shared.run()
