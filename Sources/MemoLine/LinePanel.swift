import AppKit

/// A transparent strip along the top of the screen that floats over every
/// app and every Space except full screen ones, never takes focus, and lets
/// clicks pass through everywhere except over the cards.
final class LinePanel: NSPanel {
    init(content: NSView) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        // Every Space, full screen ones included. Whether the line comes down
        // over a full screen app is up to the user, see FullScreen.showLineOver.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
        contentView = content
    }

    private var retractWork: DispatchWorkItem?
    private var displayID: NSNumber?

    var placementScreen: NSScreen? {
        NSScreen.screens.first { Self.displayID(of: $0) == displayID }
    }

    /// Keep the current display when its geometry changes and fall back to the
    /// pointer if that display has disconnected.
    func screenParametersChanged() {
        placeOnScreen(placementScreen)
    }

    func showLine() {
        retractWork?.cancel()
        retractWork = nil
        orderFrontRegardless()
    }

    func retractLine() {
        ignoresMouseEvents = true
        retractWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.orderOut(nil)
            self?.retractWork = nil
        }
        retractWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Two-finger swipes and the scroll wheel, for moving along a long line.
    var onScroll: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let onScroll {
            onScroll(event)
        } else {
            super.sendEvent(event)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The line hangs on the screen you are using, which is the one with the
    /// pointer: that is where the new memo just landed.
    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        return screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? screens.first
    }

    private static func displayID(of screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    func placeOnScreen(_ screen: NSScreen? = nil) {
        guard let screen = screen ?? Self.screenUnderPointer() else { return }
        displayID = Self.displayID(of: screen)
        let visible = screen.visibleFrame
        let height = Layout.panelHeight
        let target = NSRect(x: visible.minX, y: visible.maxY - height,
                            width: visible.width, height: height)
        if frame != target { setFrame(target, display: true) }
    }
}
