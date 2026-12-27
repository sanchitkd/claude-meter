import AppKit

final class IslandPanel: NSPanel {
    var onDragBegan: (() -> Void)?
    var onDragMoved: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private static let dragThreshold: CGFloat = 4
    private var pressLocation: NSPoint?
    private var isDragging = false

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// AppKit may otherwise nudge the window below the menu bar or back inside the screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// Dragging is handled here rather than with a SwiftUI gesture: the window moves with the
    /// pointer, so positions measured inside it would jitter. Screen coordinates do not.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            isDragging = false
            // Control-click opens the context menu.
            pressLocation = event.modifierFlags.contains(.control) ? nil : NSEvent.mouseLocation

        case .leftMouseDragged:
            if isDragging {
                onDragMoved?()
                return
            }
            if let start = pressLocation {
                let now = NSEvent.mouseLocation
                if hypot(now.x - start.x, now.y - start.y) >= Self.dragThreshold {
                    isDragging = true
                    // Move the press far outside the content first, so dropping the pill is
                    // not also a click (a refresh, or whichever button was under the pointer).
                    sendAway(.leftMouseDragged, basedOn: event)
                    onDragBegan?()
                    return
                }
            }

        case .leftMouseUp:
            pressLocation = nil
            if isDragging {
                isDragging = false
                sendAway(.leftMouseUp, basedOn: event)
                onDragEnded?()
                return
            }

        default:
            break
        }
        super.sendEvent(event)
    }

    private func sendAway(_ type: NSEvent.EventType, basedOn event: NSEvent) {
        guard let away = NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: -10_000, y: -10_000),
            modifierFlags: event.modifierFlags,
            timestamp: event.timestamp,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: event.eventNumber,
            clickCount: 1,
            pressure: 0
        ) else { return }
        super.sendEvent(away)
    }
}
