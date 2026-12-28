import SwiftUI

struct ProfileIconEditor: View {
    let name: String
    let source: ProfileIconSource
    let placement: OverlayStyle
    let onSave: (ProfileIconOptions) -> Void

    @State private var options: ProfileIconOptions
    @Environment(\.dismiss) private var dismiss

    init(name: String, source: ProfileIconSource, placement: OverlayStyle,
         options: ProfileIconOptions, onSave: @escaping (ProfileIconOptions) -> Void) {
        self.name = name
        self.source = source
        self.placement = placement
        self.onSave = onSave
        _options = State(initialValue: options)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(name).font(.title2.bold())

            let preview = source.image(options: options, placement: placement)
            HStack(alignment: .bottom, spacing: 8) {
                Image(nsImage: preview).resizable().frame(width: 112, height: 112)
                    .accessibilityLabel("Icon preview")
                Image(nsImage: preview).resizable().frame(width: 36, height: 36)
                    .accessibilityLabel("Small icon preview")
            }
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))

            Picker("Style", selection: $options.style) {
                ForEach(ProfileIconOptions.Style.allCases) { Text($0.title).tag($0) }
            }
            if source.overlay == .letter {
                TextField("Initials", text: $options.initials, prompt: Text(source.automaticInitials))
                if initialsTooLong {
                    Text("Use up to three characters.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                ColorPicker("Color", selection: accent, supportsOpacity: false)
                    .disabled(options.style == .chromeBadge && source.overlay != .letter)
                if options.accent != nil {
                    Button("Use Automatic Color") { options.accent = nil }
                }
            }

            HStack {
                Button("Reset Style") { options = ProfileIconOptions() }
                    .disabled(options == ProfileIconOptions())
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(options)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(initialsTooLong)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private var initialsTooLong: Bool {
        source.overlay == .letter && ProfileIconOptions.singleLineInitials(options.initials).count > 3
    }

    private var accent: Binding<Color> {
        Binding(
            get: { Color(nsColor: options.accent.map(Icons.color) ?? source.automaticColor) },
            set: { if let hex = Icons.hex(NSColor($0)) { options.accent = hex } }
        )
    }
}
