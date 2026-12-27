import AppKit
import Combine
import SwiftUI

@MainActor
public final class IslandPanelController {
    private enum Mode { case collapsed, expanded, dragging }

    /// How long the pointer must rest on the pill before the card opens. Long enough to grab
    /// the pill, or to cross it on the way to a menu, without the card getting in the way.
    private static let hoverDelay = Duration.milliseconds(180)
    /// Lets the closing animation finish before the window shrinks around the pill.
    private static let closeDuration = Duration.milliseconds(500)

    private let panel: IslandPanel
    private let presentation: IslandPresentation
    private var cancellables: Set<AnyCancellable> = []
    private let settings: SettingsManager

    private var mode = Mode.collapsed
    private var geometry = PillGeometry(screen: .zero, notch: nil)
    private var currentDisplayID: CGDirectDisplayID = 0
    private var pillCenter: CGFloat = 0
    /// Pointer position relative to the pill's centre while dragging.
    private var grabOffset: CGFloat = 0
    /// The one pending step: open after a rest, close when the pointer leaves, or shrink.
    private var pending: Task<Void, Never>?

    public init<Content: View>(
        rootView: Content,
        settings: SettingsManager,
        presentation: IslandPresentation
    ) {
        self.settings = settings
        self.presentation = presentation
        let panelSize = PillGeometry.pillWindow
        let hostingController = NSHostingController(rootView: rootView)
        // This class owns the window size. By default SwiftUI resizes the window to fit its
        // content as well, and the two disagreed: the window stayed pill-sized, which cut the
        // card and the shadow off square and left the pill well to the left of its spot.
        hostingController.sizingOptions = []
        hostingController.view.frame = NSRect(origin: .zero, size: panelSize)
        hostingController.view.wantsLayer = true
        hostingController.view.layer?.backgroundColor = NSColor.clear.cgColor

        self.panel = IslandPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        panel.contentViewController = hostingController
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        panel.ignoresMouseEvents = false
        panel.appearance = NSAppearance(named: .darkAqua)   // pill + card always dark

        panel.onDragBegan = { [weak self] in self?.dragBegan() }
        panel.onDragMoved = { [weak self] in self?.dragMoved() }
        panel.onDragEnded = { [weak self] in self?.dragEnded() }
        presentation.onHover = { [weak self] inside in self?.hoverChanged(inside) }

        observeScreens()
        reposition()
    }

    public func show() {
        reposition()
        panel.orderFrontRegardless()
    }

    public func reposition() {
        // Dropping the pill saves its position, which lands back here.
        guard mode != .dragging, let screen = targetScreen() else { return }
        geometry = PillGeometry(screen: screen.frame, notch: notchSpan(of: screen))
        currentDisplayID = displayID(of: screen)
        if let saved = settings.pillPositions[String(currentDisplayID)] {
            pillCenter = geometry.center(forFraction: saved)
        } else {
            pillCenter = geometry.defaultCenter
        }

        pending?.cancel()
        mode = .collapsed
        presentation.isExpanded = false
        presentation.pillOffset = geometry.pillOffset(forPill: pillCenter)
        showPillWindow()
        panel.orderFrontRegardless()
        NSLog("ClaudeMeter: pill on screen \(screen.frame) centre \(Int(pillCenter)) notch=\(geometry.notch != nil)")
    }

    private func showPillWindow() {
        panel.setFrame(geometry.pillWindowFrame(forPill: pillCenter), display: true)
    }

    /// Measured from the widths of the usable strips either side, which hold wherever this
    /// screen sits in the display arrangement.
    private func notchSpan(of screen: NSScreen) -> ClosedRange<CGFloat>? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else { return nil }
        let start = screen.frame.minX + left.width
        let end = screen.frame.maxX - right.width
        return start < end ? start...end : nil
    }

    // MARK: - Hover card

    private func hoverChanged(_ inside: Bool) {
        // Closing is not driven from here: resizing the window can report a false exit.
        guard mode == .collapsed, inside else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.hoverDelay)
                guard let self, !Task.isCancelled else { return }
                let resting = self.geometry.pillHoverRect(forPill: self.pillCenter)
                    .contains(NSEvent.mouseLocation)
                guard resting else {
                    // This may have interrupted a closing card, so finish the job.
                    self.shrinkAfterClosing()
                    return
                }
                if NSEvent.pressedMouseButtons == 0 {
                    self.expand()
                    return
                }
            }
        }
    }

    private func expand() {
        mode = .expanded
        // Grow the window first. The pill does not move on screen, and the card then has room.
        panel.setFrame(geometry.cardWindowFrame(forPill: pillCenter), display: true)
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self, !Task.isCancelled else { return }
            self.setExpanded(true)
            while true {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                let inside = self.geometry.cardHoverRect(forPill: self.pillCenter)
                    .contains(NSEvent.mouseLocation)
                if !inside, NSEvent.pressedMouseButtons == 0 { break }
            }
            self.collapse()
        }
    }

    private func collapse() {
        mode = .collapsed
        setExpanded(false)
        shrinkAfterClosing()
    }

    private func shrinkAfterClosing() {
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.closeDuration)
            guard let self, !Task.isCancelled else { return }
            self.showPillWindow()
        }
    }

    private func setExpanded(_ expanded: Bool) {
        let animation: Animation? = settings.animationsEnabled
            ? .spring(response: 0.34, dampingFraction: 0.82) : nil
        withAnimation(animation) { presentation.isExpanded = expanded }
    }

    // MARK: - Dragging

    private func dragBegan() {
        pending?.cancel()
        mode = .dragging
        // From the pill, keep hold of the spot that was grabbed. From the open card, the pill
        // may be some way off, so bring it to the pointer.
        let distance = NSEvent.mouseLocation.x - pillCenter
        grabOffset = abs(distance) <= PillGeometry.pill.width / 2 ? distance : 0
        // Not animated: the window shrinks on the next move, and would cut off a closing card.
        presentation.isExpanded = false
    }

    private func dragMoved() {
        guard mode == .dragging else { return }
        pillCenter = geometry.clamp(NSEvent.mouseLocation.x - grabOffset)
        showPillWindow()
    }

    private func dragEnded() {
        guard mode == .dragging else { return }
        dragMoved()
        mode = .collapsed
        presentation.pillOffset = geometry.pillOffset(forPill: pillCenter)
        settings.pillPositions[String(currentDisplayID)] = geometry.fraction(for: pillCenter)
    }

    private func targetScreen() -> NSScreen? {
        switch settings.pillScreenMode {
        case .builtIn:    return builtInScreen() ?? NSScreen.main ?? NSScreen.screens.first
        case .activeScreen: return NSScreen.main ?? mouseScreen() ?? NSScreen.screens.first
        case .underMouse: return mouseScreen() ?? NSScreen.main ?? NSScreen.screens.first
        case .specific:
            let wanted = CGDirectDisplayID(settings.pillDisplayID)
            // Not connected (or never chosen): the primary display, never the mouse. Reposition
            // only runs at launch and on display changes, so a mouse fallback parks the pill
            // wherever the cursor happened to be at that instant.
            return NSScreen.screens.first(where: { displayID(of: $0) == wanted })
                ?? NSScreen.screens.first
        }
    }
    private func mouseScreen() -> NSScreen? {
        let m = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) })
    }
    private func builtInScreen() -> NSScreen? {
        NSScreen.screens.first(where: { displayID(of: $0) != 0 && CGDisplayIsBuiltin(displayID(of: $0)) != 0 })
    }
    private func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0
    }

    private func observeScreens() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.reposition() } }
            .store(in: &cancellables)
        settings.$pillScreenMode.combineLatest(settings.$pillDisplayID, settings.$pillPositions)
            .sink { [weak self] _, _, _ in Task { @MainActor [weak self] in self?.reposition() } }
            .store(in: &cancellables)
    }
}
