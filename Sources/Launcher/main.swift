// Sends the selected profile to the Chrome Dock app, which owns Accessibility access.

import AppKit

let info = Bundle.main.infoDictionary ?? [:]
let profile = info[ChromeDockBrand.profileKey] as? String ?? ""

var components = URLComponents()
components.scheme = ChromeDockBrand.scheme
components.host = "switch"
components.queryItems = [URLQueryItem(name: "profile", value: profile)]

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

func showError(_ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Chrome Dock couldn’t open this profile"
    alert.informativeText = message
    alert.runModal()
}

guard let helper = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChromeDockBrand.bundleID),
      let request = components.url else {
    showError("Open Chrome Dock.app before using a profile icon.")
    exit(1)
}

if let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first {
    if #available(macOS 14.0, *) { app.yieldActivation(to: chrome) }
    chrome.activate()
}

let configuration = NSWorkspace.OpenConfiguration()
configuration.activates = false
var finished = false
NSWorkspace.shared.open([request], withApplicationAt: helper, configuration: configuration) { _, error in
    DispatchQueue.main.async {
        if let error { showError(error.localizedDescription) }
        finished = true
    }
}
let deadline = Date().addingTimeInterval(10)
while !finished && Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
