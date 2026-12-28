import ServiceManagement

enum LoginStartup {
    private static let configuredKey = "LoginStartupConfigured"
    private static let service = SMAppService.loginItem(identifier: ChromeDockBrand.loginItemID)

    static var status: SMAppService.Status { service.status }

    static func enableAfterSetup() throws {
        guard !UserDefaults.standard.bool(forKey: configuredKey) else { return }
        try setEnabled(true)
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled && status != .enabled && status != .requiresApproval {
            do {
                try service.register()
            } catch {
                // Some versions report pending approval as an error from register().
                guard status == .enabled || status == .requiresApproval else { throw error }
            }
        } else if !enabled && (status == .enabled || status == .requiresApproval) {
            try service.unregister()
        }
        UserDefaults.standard.set(true, forKey: configuredKey)
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
