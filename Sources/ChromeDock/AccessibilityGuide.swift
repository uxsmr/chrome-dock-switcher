import AppKit
import ApplicationServices
import Darwin
import PermissionFlow

@MainActor
final class AccessibilityGuide {
    private lazy var controller = PermissionFlowController(configuration: .init(
        requiredAppURLs: [Bundle.main.bundleURL],
        promptForAccessibilityTrust: false
    ))
    private var requested = false

    static var usesSystemPicker: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    static var paneName: String {
        String(localized: PermissionFlowResources.accessibilityNameResource)
    }

    static var canControlChrome: Bool { checkChromeAccess(request: false) }

    // The target key is public starting with the 27.3 SDK. Resolve it at runtime
    // so builds made with an older SDK can still use app-specific grants.
    private static let targetBundleOption: CFString? = {
        guard usesSystemPicker, let symbols = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(symbols) }
        return dlsym(symbols, "kAXTrustedCheckOptionTargetBundleIdentifier")?
            .assumingMemoryBound(to: CFString?.self).pointee
    }()

    @discardableResult
    private static func checkChromeAccess(request: Bool) -> Bool {
        if !request && targetBundleOption == nil { return AXIsProcessTrusted() }
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        var options: [String: Any] = [promptKey: request]
        if let targetBundleOption {
            options[targetBundleOption as String] = Chrome.bundleID
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    var keepsSetupInBackground: Bool {
        guard requested, let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return bundleID == "com.apple.systempreferences" || Self.isAuthenticationService(bundleID)
    }

    func open() {
        requested = true
        if Self.usesSystemPicker {
            Self.checkChromeAccess(request: true)
            NSWorkspace.shared.open(PermissionFlowPane.accessibility.settingsURL)
            return
        }
        let pointer = NSEvent.mouseLocation
        controller.authorize(pane: .accessibility, sourceFrameInScreen: CGRect(origin: pointer, size: CGSize(width: 1, height: 1)))
    }

    func refresh(approved: Bool) {
        if approved {
            close()
        } else if requested, !Self.usesSystemPicker,
                  let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  Self.isAuthenticationService(bundleID) {
            controller.closePanel()
        }
    }

    func close() {
        guard requested else { return }
        if !Self.usesSystemPicker { controller.closePanel() }
        requested = false
    }

    private static func isAuthenticationService(_ bundleID: String) -> Bool {
        bundleID == "com.apple.SecurityAgent" || bundleID.hasPrefix("com.apple.LocalAuthentication")
    }
}
