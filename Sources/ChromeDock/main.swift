// Chrome Dock: one Dock icon per Chrome profile.
//
// Opened directly, Chrome Dock shows setup. At login it stays in the background
// and handles profile clicks through its URL scheme.

import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var model: SetupModel?
    private var skipInitialOpen = CommandLine.arguments.contains(ChromeDockBrand.backgroundArgument)

    func applicationWillFinishLaunching(_ notification: Notification) {
        let events = NSAppleEventManager.shared()
        events.setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                               forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        events.setEventHandler(self, andSelector: #selector(handleOpen(_:reply:)),
                               forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenApplication))
        NSApp.mainMenu = mainMenu()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func windowWillClose(_ notification: Notification) {
        model?.close()
        model = nil
        window = nil
    }

    @objc private func handleOpen(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        if skipInitialOpen {
            skipInitialOpen = false
            return
        }
        showWindow()
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let components = URLComponents(string: text), components.scheme == ChromeDockBrand.scheme,
              components.host == "switch",
              let profile = components.queryItems?.first(where: { $0.name == "profile" })?.value, !profile.isEmpty
        else {
            log("ERROR: ignored URL \(event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue ?? "?")")
            return
        }
        guard AccessibilityGuide.canControlChrome else {
            if model?.keepsSetupInBackground != true {
                log("Not trusted for Accessibility; showing setup")
                showWindow()
            }
            return
        }
        Task {
            do {
                try await Chrome.switchTo(profile)
            } catch {
                log("ERROR: \(error.localizedDescription)")
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Couldn't switch to \(profile)"
                alert.informativeText = "\(error.localizedDescription)\n\nDetails: ~/Library/Logs/Chrome Dock.log"
                alert.runModal()
            }
        }
    }

    private func showWindow() {
        if window == nil {
            let model = SetupModel()
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
            window.title = ChromeDockBrand.name
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.model = model
            self.window = window
        }
        model?.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            // Once launched, finish ordering the setup window only while we still have focus.
            guard NSApp.isActive, let self, self.model?.keepsSetupInBackground == false,
                  let window = self.window, !window.isKeyWindow else { return }
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func mainMenu() -> NSMenu {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        appItem.submenu?.addItem(withTitle: "Quit Chrome Dock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(appItem)
        let editItem = NSMenuItem()
        editItem.submenu = NSMenu(title: "Edit")
        editItem.submenu?.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editItem.submenu?.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editItem.submenu?.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu?.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu?.addItem(.separator())
        editItem.submenu?.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(editItem)
        return menu
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
