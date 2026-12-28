import AppKit
import Shared

enum SetupFailure: LocalizedError {
    case command(String)

    var errorDescription: String? {
        switch self {
        case .command(let details): return details
        }
    }
}

final class ProfileListView: NSView {
    override var isFlipped: Bool { true }
}

final class SetupApp: NSObject, NSApplicationDelegate {
    private let installation = Installation(demo: CommandLine.arguments.contains("--demo"))
    private let list = NSStackView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let listHint = NSTextField(wrappingLabelWithString: "")
    private let apply = NSButton(title: "Apply to Dock", target: nil, action: nil)
    private let refresh = NSButton(title: "Refresh", target: nil, action: nil)
    private let manual = NSButton(title: "Manual Entry…", target: nil, action: nil)
    private let accessibility = NSButton(title: "Accessibility Settings", target: nil, action: nil)
    private let chromeAccess = NSButton(title: "Chrome Access…", target: nil, action: nil)
    private let chooseFile = NSButton(title: "Choose File…", target: nil, action: nil)
    private var profileIndexURL: URL?
    private var window: NSWindow!
    private var checkboxes: [(Profile, NSButton)] = []
    private var busy = false
    private var manualProfiles: [String] = UserDefaults.standard.stringArray(forKey: "ManualChromeProfiles") ?? []

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        loadProfiles()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func configureWindow() {
        let title = NSTextField(labelWithString: "Choose Dock profiles")
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: "Create new profiles in Chrome, then click Refresh.")
        subtitle.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = ProfileListView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 12
        list.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(list)

        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 4
        status.setContentCompressionResistancePriority(.required, for: .vertical)
        listHint.textColor = .secondaryLabelColor

        apply.target = self
        apply.action = #selector(applySelection)
        apply.bezelStyle = .rounded
        apply.keyEquivalent = "\r"
        refresh.target = self
        refresh.action = #selector(refreshProfiles)
        manual.target = self
        manual.action = #selector(editManualProfiles)
        accessibility.target = self
        accessibility.action = #selector(openAccessibility)
        chromeAccess.target = self
        chromeAccess.action = #selector(openChromeAccess)
        chromeAccess.isHidden = true
        chooseFile.target = self
        chooseFile.action = #selector(chooseProfileIndex)
        chooseFile.isHidden = true
        let settings = NSStackView(views: [accessibility, chooseFile, chromeAccess])
        settings.alignment = .centerY
        settings.spacing = 8

        let footer = NSStackView(views: [refresh, manual, NSView(), apply])
        footer.alignment = .centerY
        footer.spacing = 8
        let content = NSStackView(views: [title, subtitle, scroll, footer, status, settings])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.setCustomSpacing(16, after: subtitle)
        content.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110),
            footer.widthAnchor.constraint(equalTo: content.widthAnchor),
            status.widthAnchor.constraint(equalTo: content.widthAnchor),
            subtitle.widthAnchor.constraint(equalTo: content.widthAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor, constant: 14),
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
            list.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -14),
            list.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -14),
        ])

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 385),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = installation.demo ? "Chrome Dock Setup Demo" : "Chrome Dock Setup"
        window.contentView = root
        window.contentMinSize = NSSize(width: 475, height: 355)
        window.center()
    }

    @objc private func refreshProfiles() {
        let selection = Set(checkboxes.filter { $0.1.state == .on }.map { $0.0.directory })
        loadProfiles(keeping: checkboxes.isEmpty ? nil : selection)
    }

    private func loadProfiles(keeping selection: Set<String>? = nil) {
        setBusy(true, message: "Reading Chrome profiles…")
        runSetup(["--list-json"]) { [weak self] result in
            guard let self else { return }
            do {
                let output = try result.get()
                let result = try JSONDecoder().decode(ProfileInventory.self, from: output)
                self.showRows(result.profiles, selection: selection ?? result.selected)
                self.chromeAccess.isHidden = true
                self.chooseFile.isHidden = true
                let hint = result.selected.isEmpty
                    ? "On first setup, enable Chrome Dock Switcher in Accessibility Settings."
                    : "Check the profiles you want to keep in the Dock."
                self.setBusy(false, message: hint)
            } catch {
                self.showRows([], selection: [])
                let blocked = (error as? ChromeProfileIndexError) == .blocked
                self.chromeAccess.isHidden = !blocked || self.installation.demo
                self.chooseFile.isHidden = self.installation.demo || !(error is ChromeProfileIndexError)
                let message = blocked
                    ? "macOS blocked Chrome’s profile list. Click Choose File and select Chrome’s Local State file to load your profiles."
                    : error.localizedDescription
                self.setBusy(false, message: message)
            }
        }
    }

    private func showRows(_ profiles: [Profile], selection: Set<String>) {
        for view in list.arrangedSubviews { view.removeFromSuperview() }
        checkboxes = profiles.map { profile in
            let check = NSButton(checkboxWithTitle: profile.name, target: nil, action: nil)
            check.state = selection.contains(profile.directory) ? .on : .off
            check.toolTip = profile.directory
            check.cell?.lineBreakMode = .byTruncatingTail
            check.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            list.addArrangedSubview(check)
            check.widthAnchor.constraint(lessThanOrEqualTo: list.widthAnchor).isActive = true
            return (profile, check)
        }
        if profiles.isEmpty {
            listHint.stringValue = "No profiles available."
            list.addArrangedSubview(listHint)
        }
    }

    @objc private func applySelection() {
        guard !busy else { return }
        let chosen = checkboxes.filter { $0.1.state == .on }.map { $0.0.directory }
        let firstInstall = !FileManager.default.fileExists(atPath: installation.helper.path)
        setBusy(true, message: "Updating your Dock…")
        runSetup(["--profiles", chosen.isEmpty ? "none" : chosen.joined(separator: ",")]) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                if chosen.isEmpty {
                    self.setBusy(false, message: "Profile icons removed from the Dock.")
                } else if firstInstall {
                    self.setBusy(false, message: "Dock updated. Enable the helper in Accessibility Settings before using the icons.")
                } else {
                    self.setBusy(false, message: "Dock updated.")
                }
            case .failure(let error):
                self.setBusy(false, message: error.localizedDescription)
            }
        }
    }

    @objc private func editManualProfiles() {
        guard !busy else { return }
        let alert = NSAlert()
        alert.messageText = "Enter Chrome profiles"
        alert.informativeText = "Open chrome://version in each Chrome profile. Enter the last folder from Profile Path and the profile name, one per line. For example, Default=Work."
        alert.addButton(withTitle: "Use Entries")
        alert.addButton(withTitle: "Use Chrome’s List")
        alert.addButton(withTitle: "Cancel")

        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 78))
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.isRichText = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.string = manualProfiles.joined(separator: "\n")
        let scroll = NSScrollView(frame: text.frame)
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn {
                let lines = text.string.split(whereSeparator: \.isNewline).map {
                    $0.trimmingCharacters(in: .whitespaces)
                }.filter { !$0.isEmpty }
                guard !lines.isEmpty else { return }
                self.manualProfiles = lines
            } else if response == .alertSecondButtonReturn {
                self.manualProfiles = []
            } else {
                return
            }
            UserDefaults.standard.set(self.manualProfiles, forKey: "ManualChromeProfiles")
            self.loadProfiles()
        }
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func setBusy(_ busy: Bool, message: String) {
        self.busy = busy
        status.stringValue = message
        apply.isEnabled = !busy && !checkboxes.isEmpty
        refresh.isEnabled = !busy
        manual.isEnabled = !busy && !installation.demo
        checkboxes.forEach { $0.1.isEnabled = !busy }
        chooseFile.isEnabled = !busy
        chromeAccess.isEnabled = !busy
    }

    @objc private func openChromeAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func chooseProfileIndex() {
        let picker = NSOpenPanel()
        picker.title = "Choose Chrome’s Local State file"
        picker.message = "Select Local State in the Chrome folder to load your profile names."
        picker.directoryURL = installation.chromeData
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "Load Profiles"
        picker.beginSheetModal(for: window) { response in
            guard response == .OK, let url = picker.url else { return }
            guard url.lastPathComponent == "Local State" else {
                self.setBusy(false, message: "Choose the file named Local State in Chrome’s data folder.")
                return
            }
            self.profileIndexURL = url
            self.loadProfiles()
        }
    }

    private func runSetup(_ arguments: [String], completion: @escaping (Result<Data, Error>) -> Void) {
        let local = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let resource = Bundle.main.resourceURL?.appendingPathComponent("DockSetup")
        let executable = resource.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
            ?? local.appendingPathComponent("DockSetup")
        let isDemo = installation.demo
        let manual = manualProfiles
        let selectedURL = profileIndexURL
        let indexURL = selectedURL ?? installation.chromeData.appendingPathComponent("Local State")

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                var options = isDemo ? ["--demo"] : manual.flatMap { ["--manual", $0] }
                var inputData: Data?
                if !isDemo && manual.isEmpty {
                    let hasScope = selectedURL?.startAccessingSecurityScopedResource() ?? false
                    defer { if hasScope { selectedURL?.stopAccessingSecurityScopedResource() } }
                    let profiles = try ChromeProfileIndex.read(from: indexURL)
                    inputData = try JSONEncoder().encode(profiles)
                    options += ["--inventory-stdin"]
                }

                let setup = Process()
                let output = Pipe()
                let input = Pipe()
                setup.executableURL = executable
                setup.arguments = options + arguments
                setup.standardOutput = output
                setup.standardError = output
                if inputData != nil { setup.standardInput = input }
                try setup.run()
                if let inputData {
                    try input.fileHandleForWriting.write(contentsOf: inputData)
                    try input.fileHandleForWriting.close()
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                setup.waitUntilExit()
                guard setup.terminationStatus == 0 else {
                    throw SetupFailure.command(String(decoding: data, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines))
                }
                return data
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

let app = NSApplication.shared
let setup = SetupApp()
app.delegate = setup
app.setActivationPolicy(.regular)
app.run()
