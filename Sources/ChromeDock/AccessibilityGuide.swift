import AppKit
import SwiftUI

struct ChromeDockDragIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> NSImageView { DragIcon() }

    func updateNSView(_ view: NSImageView, context: Context) {}

    private final class DragIcon: NSImageView, NSDraggingSource {
        init() {
            super.init(frame: .zero)
            image = NSApp.applicationIconImage
            imageScaling = .scaleProportionallyUpOrDown
            setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            toolTip = "Drag Chrome Dock into the Accessibility list"
            setAccessibilityLabel("Chrome Dock app. Drag into the Accessibility list.")
        }

        required init?(coder: NSCoder) { return nil }

        override var intrinsicContentSize: NSSize { NSSize(width: 44, height: 44) }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            NSCursor.closedHand.set()
        }

        override func mouseUp(with event: NSEvent) {
            NSCursor.openHand.set()
        }

        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48), contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            NSCursor.openHand.set()
        }
    }
}

@MainActor
final class AccessibilityGuide: NSObject, NSWindowDelegate {
    private static let settingsID = "com.apple.systempreferences"
    private var panel: NSPanel?

    func open() {
        if panel == nil {
            let view = HStack(spacing: 12) {
                ChromeDockDragIcon().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Accessibility access is off").font(.headline)
                    Text("Drag Chrome Dock into the list, then turn on its switch.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Already listed? Turn on Chrome Dock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 310)

            let guide = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 310, height: 100),
                                styleMask: [.titled, .closable, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            guide.title = "Chrome Dock Setup"
            guide.contentViewController = NSHostingController(rootView: view)
            guide.isFloatingPanel = true
            guide.hidesOnDeactivate = false
            guide.isReleasedWhenClosed = false
            guide.delegate = self
            panel = guide
        }

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refresh(approved: false)
    }

    func refresh(approved: Bool) {
        guard let panel else { return }
        guard !approved else {
            close()
            return
        }
        guard let settings = NSWorkspace.shared.frontmostApplication,
              settings.bundleIdentifier == Self.settingsID,
              let frame = settingsFrame(settings.processIdentifier),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }) else {
            panel.orderOut(nil)
            return
        }

        let gap: CGFloat = 12
        let available = screen.visibleFrame
        let size = panel.frame.size
        let fitsBelow = frame.minY - gap - size.height >= available.minY
        let fitsBeside = frame.maxX + gap + size.width <= available.maxX
        let proposedX = fitsBeside && !fitsBelow ? frame.maxX + gap : frame.maxX - size.width
        let proposedY = fitsBelow ? frame.minY - gap - size.height
            : fitsBeside ? frame.midY - size.height / 2 : frame.minY + gap
        let x = min(max(proposedX, available.minX), available.maxX - size.width)
        let y = min(max(proposedY, available.minY), available.maxY - size.height)
        let origin = NSPoint(x: x.rounded(), y: y.rounded())
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        panel = nil
    }

    // Window bounds are sufficient to place the guide; macOS supplies them
    // without permission to capture another app’s screen.
    private func settingsFrame(_ pid: pid_t) -> NSRect? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]],
              let screenTop = NSScreen.screens.first?.frame.maxY else { return nil }
        for window in windows where window[kCGWindowOwnerPID as String] as? Int == Int(pid) {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 300, frame.height >= 240 else { continue }
            return CGRect(x: frame.minX, y: screenTop - frame.maxY, width: frame.width, height: frame.height)
        }
        return nil
    }
}
