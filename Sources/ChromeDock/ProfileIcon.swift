import AppKit

enum OverlayKind: String { case letter, picture, none }

struct ProfileIconOptions: Codable, Equatable {
    enum Style: String, CaseIterable, Identifiable, Codable {
        case chromeBadge, colorTile

        var id: String { rawValue }
        var title: String { self == .chromeBadge ? "Chrome Badge" : "Color Tile" }
    }

    var style: Style = .chromeBadge
    var initials = ""
    var accent: Int?

    static func cleanInitials(_ text: String) -> String {
        String(singleLineInitials(text).prefix(3))
    }

    static func singleLineInitials(_ text: String) -> String {
        let singleLine = text.components(separatedBy: .newlines).joined()
        return singleLine.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
struct ProfileIconSource {
    let automaticInitials: String
    let automaticColor: NSColor
    let background: NSImage?
    let picture: NSImage?
    let overlay: OverlayKind

    func image(options: ProfileIconOptions, placement: OverlayStyle) -> NSImage {
        let initials = ProfileIconOptions.cleanInitials(options.initials)
        let color = options.accent.map(Icons.color) ?? automaticColor
        let content: Icons.Overlay? = switch overlay {
        case .letter: .letter(initials.isEmpty ? automaticInitials : initials)
        case .picture: picture.map(Icons.Overlay.picture)
        case .none: nil
        }

        switch options.style {
        case .chromeBadge:
            return Icons.compose(base: background ?? Icons.chromeIcon, clipBase: background != nil,
                                 overlay: content, accent: color,
                                 textColor: options.accent == nil ? .white : Icons.contrastingText(on: color),
                                 style: placement)
        case .colorTile:
            return Icons.colorTile(accent: color, overlay: content)
        }
    }
}
