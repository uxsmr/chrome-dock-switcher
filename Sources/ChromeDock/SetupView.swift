// The setup window: Accessibility status, the profiles found in Chrome, and one
// button that creates, refreshes and removes the Dock launchers.

import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class SetupModel: ObservableObject {
    struct Row: Identifiable {
        var id: String { name }
        let name: String
        let inChrome: Bool
        let installed: URL?
        let icon: NSImage
        let iconSource: ProfileIconSource?
        /// Why this profile can't get a launcher (a name clash), if it can't.
        let problem: String?
    }

    @Published var trusted = AccessibilityGuide.canControlChrome
    @Published var chromeRunning = Chrome.running != nil
    /// Empty unless the Profiles menu was read successfully just now, so a failed
    /// read can never make installed launchers look stale and get them removed.
    @Published var rows: [Row] = []
    @Published var status: String?
    @Published var working = false
    @Published var showingOverlay = false
    @Published private(set) var loginStatus = LoginStartup.status
    private var timer: Timer?
    private let accessibilityGuide = AccessibilityGuide()
    private var lastProfiles: [String]?
    private var lastLaunchers: [String: URL] = [:]

    /// Profiles the user switched off. Everything else in Chrome is on, so new
    /// profiles get an icon on the next update and a switched-off one stays off.
    private static let deselectedKey = "DeselectedProfiles"
    @Published private var deselected = Set(UserDefaults.standard.stringArray(forKey: deselectedKey) ?? [])

    /// Overlay per profile; profiles not listed get a letter.
    private static let overlaysKey = "Overlays"
    private var overlays = UserDefaults.standard.dictionary(forKey: overlaysKey) as? [String: String] ?? [:]

    private static let iconOptionsKey = "ProfileIconOptions"
    private var profileIcons: [String: ProfileIconOptions] = {
        guard let data = UserDefaults.standard.data(forKey: iconOptionsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: ProfileIconOptions].self, from: data)) ?? [:]
    }()

    /// Position and size of the overlay on Chrome Badge icons.
    @Published var style = OverlayStyle.saved {
        didSet { style.save(); refresh() }
    }

    init() {
        refresh()
        if !Launchers.installed().isEmpty { status = configureLoginAfterSetup() }
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(rebuildIcons: false) }
        }
    }

    func close() {
        timer?.invalidate()
        accessibilityGuide.close()
    }

    var startsAtLogin: Bool { loginStatus == .enabled || loginStatus == .requiresApproval }

    func setStartsAtLogin(_ enabled: Bool) {
        do {
            try LoginStartup.setEnabled(enabled)
        } catch {
            status = "Couldn’t change startup: \(error.localizedDescription)"
        }
        loginStatus = LoginStartup.status
    }

    private func configureLoginAfterSetup() -> String? {
        defer { loginStatus = LoginStartup.status }
        do {
            try LoginStartup.enableAfterSetup()
            return nil
        } catch {
            return "Couldn’t enable startup: \(error.localizedDescription)"
        }
    }

    func isSelected(_ row: Row) -> Bool { row.inChrome && row.problem == nil && !deselected.contains(row.name) }

    func setSelected(_ row: Row, _ on: Bool) {
        if on { deselected.remove(row.name) } else { deselected.insert(row.name) }
        UserDefaults.standard.set(deselected.sorted(), forKey: Self.deselectedKey)
    }

    /// Profiles in Chrome's menu order, plus launchers whose profile is gone.
    @discardableResult
    func refresh(rebuildIcons: Bool = true) -> Bool {
        let approved = AccessibilityGuide.canControlChrome
        if trusted != approved { trusted = approved }
        let startup = LoginStartup.status
        if loginStatus != startup { loginStatus = startup }
        accessibilityGuide.refresh(approved: trusted)
        let chrome = Chrome.running
        if chromeRunning != (chrome != nil) { chromeRunning = chrome != nil }
        guard trusted, let menu = chrome.flatMap(Chrome.profilesMenu) else {
            lastProfiles = nil
            if !rows.isEmpty { rows = [] }
            return false
        }
        let names = menu.profiles.map(\.name)
        let installed = Launchers.installed()
        if !rebuildIcons, names == lastProfiles, installed == lastLaunchers { return true }
        lastProfiles = names
        lastLaunchers = installed
        let sortedNames = Set(names).sorted()
        let letters = Dictionary(uniqueKeysWithValues: zip(sortedNames, Icons.letters(for: sortedNames)))
        let targetKeys = Launchers.collisionKeys(for: names)
        let targetCounts = Dictionary(grouping: targetKeys, by: { $0 }).mapValues(\.count)
        var seen = Set<String>()
        var rows = names.enumerated().compactMap { i, name -> Row? in
            guard seen.insert(name).inserted else { return nil }
            let clash = targetCounts[targetKeys[i], default: 0] > 1
            let custom = NSImage(contentsOf: Launchers.customIconURL(for: name))
            var kind = overlays[name].flatMap(OverlayKind.init) ?? .letter
            let picture = kind == .picture ? NSImage(contentsOf: Launchers.overlayPictureURL(for: name)) : nil
            if kind == .picture && picture == nil { kind = .letter }
            let source = ProfileIconSource(automaticInitials: letters[name] ?? "?", automaticColor: Icons.automaticColor(for: name),
                                           background: custom, picture: picture, overlay: kind)
            return Row(name: name, inChrome: true, installed: installed[name],
                       icon: source.image(options: iconOptions(for: name), placement: style), iconSource: source,
                       problem: clash ? "Rename one of the profiles with matching names in Chrome." : nil)
        }
        for (name, url) in installed.sorted(by: { $0.key < $1.key }) where !names.contains(name) {
            rows.append(Row(name: name, inChrome: false, installed: url,
                            icon: NSWorkspace.shared.icon(forFile: url.path), iconSource: nil,
                            problem: nil))
        }
        self.rows = rows
        return true
    }

    func iconOptions(for name: String) -> ProfileIconOptions { profileIcons[name] ?? ProfileIconOptions() }

    func setIconOptions(_ options: ProfileIconOptions, for name: String) {
        var saved = options
        saved.initials = ProfileIconOptions.cleanInitials(saved.initials)
        var updated = profileIcons
        updated[name] = saved == ProfileIconOptions() ? nil : saved
        do {
            let data = try JSONEncoder().encode(updated)
            UserDefaults.standard.set(data, forKey: Self.iconOptionsKey)
            profileIcons = updated
            status = "Icon saved. Click \(hasInstalled ? "Update" : "Create") Dock Icons to apply it."
            refresh()
        } catch {
            status = "Couldn’t save the icon settings: \(error.localizedDescription)"
        }
    }

    var keepsSetupInBackground: Bool { accessibilityGuide.keepsSetupInBackground }

    func openAccessibilitySettings() { accessibilityGuide.open() }

    func startChrome() {
        Task {
            do { _ = try await Chrome.runningOrLaunch() } catch { status = error.localizedDescription }
            refresh()
        }
    }

    func chooseIcon(for row: Row) {
        if pickImage("Choose a background image for \(row.name)", saveTo: Launchers.customIconURL(for: row.name)) {
            status = "Background set. Click Update Dock Icons to apply it."
        }
        refresh()
    }

    func resetIcon(for row: Row) {
        do {
            try FileManager.default.removeItem(at: Launchers.customIconURL(for: row.name))
        } catch CocoaError.fileNoSuchFile {
        } catch {
            status = "Couldn’t remove the custom background. \(error.localizedDescription)"
            return
        }
        status = "Chrome icon restored. Click Update Dock Icons to apply it."
        refresh()
    }

    func chooseOverlayPicture(for row: Row) {
        if pickImage("Choose a picture for \(row.name)", saveTo: Launchers.overlayPictureURL(for: row.name)) {
            setOverlay(row, .picture)
        }
    }

    func setOverlay(_ row: Row, _ kind: OverlayKind) {
        overlays[row.name] = kind.rawValue
        UserDefaults.standard.set(overlays, forKey: Self.overlaysKey)
        status = "Overlay changed. Click Update Dock Icons to apply it."
        refresh()
    }

    /// Asks for an image and stores it as a 1024 px PNG. False if cancelled or unreadable.
    private func pickImage(_ message: String, saveTo target: URL) -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            guard let image = NSImage(contentsOf: url), image.isValid, let cg = Icons.bitmap(image, px: 1024, cropToFill: true),
                  let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
                throw ChromeDockError("\(url.lastPathComponent) can't be read as an image.")
            }
            try FileManager.default.createDirectory(at: Launchers.customIcons, withIntermediateDirectories: true)
            try png.write(to: target, options: .atomic)
            return true
        } catch {
            status = "Couldn't use that image: \(error.localizedDescription)"
            return false
        }
    }

    var hasInstalled: Bool { rows.contains { $0.installed != nil } }

    /// Creates or refreshes the selected launchers and removes the unselected ones.
    func apply() {
        guard !working else { return }
        guard refresh() else {
            status = "Chrome’s profiles are temporarily unavailable. Try again with Chrome open."
            return
        }
        working = true
        defer { working = false; refresh() }
        var created: [URL] = [], removed: [String: URL] = [:], errors: [String] = []
        var imageChanged = false
        let actionable = rows.filter { $0.problem == nil }
        // Removals first: a renamed profile ("A/B" → "A-B") can map to the same
        // app path, and must not have its new launcher removed as the stale one.
        for row in actionable where !isSelected(row) {
            guard let url = row.installed else { continue }
            guard let id = Launchers.bundleID(at: url) else { continue }
            do {
                try Launchers.remove(url)
                removed[id] = url
            } catch {
                log("ERROR: \(error.localizedDescription)")
                errors.append(error.localizedDescription)
            }
        }
        for row in actionable where isSelected(row) {
            do {
                let result = try Launchers.create(profile: row.name, icon: row.icon)
                created.append(result.url)
                imageChanged = imageChanged || result.imageChanged
            } catch {
                log("ERROR: \(error.localizedDescription)")
                errors.append(error.localizedDescription)
            }
        }
        var lines: [String] = []
        do {
            try DockPins.update(adding: created, removing: removed, imageChanged: imageChanged)
            if !created.isEmpty {
                lines.append("\(created.count) profile icon\(created.count == 1 ? "" : "s") pinned to the Dock.")
                if let error = configureLoginAfterSetup() { errors.append(error) }
            }
            if !removed.isEmpty { lines.append("\(removed.count) removed.") }
        } catch {
            log("ERROR: \(error.localizedDescription)")
            errors.append(error.localizedDescription)
        }
        status = lines.isEmpty && errors.isEmpty ? "The Dock is up to date." : (lines + errors).joined(separator: "\n")
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @State private var editingIcon: SetupModel.Row?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ChromeDockBrand.name).font(.title2.bold())
                    Text("One Dock icon per Chrome profile. Clicking it brings that profile's window to the front.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !model.trusted {
                accessibilityNotice
            } else if !model.chromeRunning {
                notice("Start Chrome to see its profiles.", detail: nil, button: "Start Chrome", action: model.startChrome)
            } else if model.rows.isEmpty {
                notice("No profiles found in Chrome's Profiles menu.", detail: "See ~/Library/Logs/Chrome Dock.log.",
                       button: nil, action: {})
            }

            if !model.rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        HStack(spacing: 12) {
                            Toggle("", isOn: Binding(get: { model.isSelected(row) }, set: { model.setSelected(row, $0) }))
                                .labelsHidden()
                                .disabled(!row.inChrome || row.problem != nil)
                            Image(nsImage: row.icon).resizable().frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.name)
                                Text(caption(row)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let source = row.iconSource {
                                Menu("Icon") {
                                    Button("Customize…") { editingIcon = row }
                                    Section("Icon Content") {
                                        choice("Initials", source.overlay == .letter) { model.setOverlay(row, .letter) }
                                        choice("Picture…", source.overlay == .picture) { model.chooseOverlayPicture(for: row) }
                                        choice("None", source.overlay == .none) { model.setOverlay(row, .none) }
                                    }
                                    Section("Chrome Badge Background") {
                                        choice("Chrome Icon", source.background == nil) { model.resetIcon(for: row) }
                                        choice("Image…", source.background != nil) { model.chooseIcon(for: row) }
                                    }
                                }
                                .fixedSize()
                                .disabled(row.problem != nil)
                            }
                        }
                        .padding(.vertical, 6)
                        if row.id != model.rows.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }

            if let status = model.status {
                Text(status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Toggle("Start at login", isOn: Binding(get: { model.startsAtLogin }, set: model.setStartsAtLogin))
                if model.loginStatus == .requiresApproval {
                    Button("Open Login Items…", action: LoginStartup.openSettings)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }

            HStack {
                Button("Show in Finder") { NSWorkspace.shared.open(Launchers.directory) }
                Button("Overlay…") { model.showingOverlay = true }
                    .disabled(model.rows.isEmpty)
                Spacer()
                Button(model.hasInstalled ? "Update Dock Icons" : "Create Dock Icons") { model.apply() }
                    .keyboardShortcut(editingIcon == nil && !model.showingOverlay ? .defaultAction : nil)
                    .disabled(model.rows.isEmpty || model.working)
            }
        }
        .padding(20)
        .frame(width: 480)
        .sheet(isPresented: $model.showingOverlay) { OverlaySettings(model: model) }
        .sheet(item: $editingIcon) { row in
            if let source = model.rows.first(where: { $0.id == row.id })?.iconSource ?? row.iconSource {
                ProfileIconEditor(name: row.name, source: source, placement: model.style,
                                  options: model.iconOptions(for: row.name)) { options in
                    model.setIconOptions(options, for: row.name)
                }
            }
        }
    }

    private var accessibilityNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Chrome Dock needs permission to control Google Chrome").font(.headline)
                    Text(accessibilityInstructions)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button(AccessibilityGuide.usesSystemPicker ? "Request Access…" : "Open System Settings…",
                   action: model.openAccessibilitySettings)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.12)))
    }

    private var accessibilityInstructions: String {
        if AccessibilityGuide.usesSystemPicker {
            return "In \(AccessibilityGuide.paneName), click + and select Chrome Dock under Recently Requested. Use Choose App… if it’s missing. Choose Google Chrome and set its access to At Any Time."
        }
        return "Enable Chrome Dock in \(AccessibilityGuide.paneName). macOS may ask you to authenticate."
    }

    private func choice(_ title: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func caption(_ row: SetupModel.Row) -> String {
        if !row.inChrome { return "No longer in Chrome; will be removed" }
        if let problem = row.problem { return problem }
        return row.installed != nil ? "In ~/Applications" : "New"
    }

    private func notice(_ text: String, detail: String?, button: String?, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if let button { Button(button, action: action) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.12)))
    }
}

/// Position and size of the overlay, with a live preview of the icons.
struct OverlaySettings: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Overlay").font(.headline)
            HStack(spacing: 12) {
                ForEach(model.rows.filter { $0.inChrome && model.iconOptions(for: $0.name).style == .chromeBadge }.prefix(4)) { row in
                    Image(nsImage: row.icon).resizable().frame(width: 72, height: 72)
                }
            }
            .frame(maxWidth: .infinity)
            Picker("Position", selection: $model.style.position) {
                ForEach(OverlayStyle.Position.allCases) { Text($0.title).tag($0) }
            }
            HStack {
                Text("Size")
                Slider(value: $model.style.size, in: OverlayStyle.sizes)
            }
            Text("Applies to Chrome Badge icons. Click Update Dock Icons afterwards.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { model.showingOverlay = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
