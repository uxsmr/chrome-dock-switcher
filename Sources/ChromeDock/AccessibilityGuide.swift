import AppKit
import PermissionFlow

@MainActor
final class AccessibilityGuide {
    private let controller = PermissionFlowController(configuration: .init(
        requiredAppURLs: [Bundle.main.bundleURL],
        promptForAccessibilityTrust: false
    ))
    private var requested = false

    static var paneName: String {
        String(localized: PermissionFlowResources.accessibilityNameResource)
    }

    var keepsSetupInBackground: Bool {
        guard requested, let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return bundleID == "com.apple.systempreferences" || Self.isAuthenticationService(bundleID)
    }

    func open() {
        requested = true
        let pointer = NSEvent.mouseLocation
        controller.authorize(pane: .accessibility, sourceFrameInScreen: CGRect(origin: pointer, size: CGSize(width: 1, height: 1)))
    }

    func refresh(approved: Bool) {
        if approved {
            close()
        } else if requested, let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  Self.isAuthenticationService(bundleID) {
            controller.closePanel()
        }
    }

    func close() {
        guard requested else { return }
        controller.closePanel()
        requested = false
    }

    private static func isAuthenticationService(_ bundleID: String) -> Bool {
        bundleID == "com.apple.SecurityAgent" || bundleID.hasPrefix("com.apple.LocalAuthentication")
    }
}
