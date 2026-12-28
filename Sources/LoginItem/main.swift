import AppKit

// The login item lives at Chrome Dock.app/Contents/Library/LoginItems/Chrome Dock Login.app.
let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
guard Bundle(url: appURL)?.bundleIdentifier == ChromeDockBrand.bundleID else {
    NSLog("Chrome Dock’s login item could not locate its containing app.")
    exit(0)
}

if NSRunningApplication.runningApplications(withBundleIdentifier: ChromeDockBrand.bundleID)
    .contains(where: { !$0.isTerminated }) {
    exit(0)
}

let configuration = NSWorkspace.OpenConfiguration()
configuration.arguments = [ChromeDockBrand.backgroundArgument]
configuration.activates = false
NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
    if let error { NSLog("Chrome Dock login launch failed: %@", error.localizedDescription) }
    exit(0)
}
RunLoop.main.run()
