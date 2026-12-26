import AppKit
import Observation
import SwiftUI

/// The menu bar icon, and the panel it drops. Pinned, the panel floats where the operator left it.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private static let pinnedKey = "pinnedFrame"
    static let heightKey = "height"
    private static let width: CGFloat = 400
    private static let minimumHeight: CGFloat = 360
    /// Where the system's own menu bar panels sit, measured against Passwords on macOS 27.
    private static let gap: CGFloat = 1
    private static let margin: CGFloat = 8

    private let agents: Agents
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = KeyPanel(
        contentRect: NSRect(x: 0, y: 0, width: width, height: minimumHeight),
        styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
        backing: .buffered,
        defer: true
    )
    private let defaults: UserDefaults
    private let pin: Pin
    private let heartbeats: Heartbeats
    private let updates: Updates
    private let openSettings: () -> Void
    private let checkForUpdates: () -> Void
    private var closedAt = Date.distantPast
    var window: NSWindow { panel }

    init(
        agents: Agents, heartbeats: Heartbeats, updates: Updates, defaults: UserDefaults = .standard,
        openSettings: @escaping () -> Void, checkForUpdates: @escaping () -> Void
    ) {
        self.agents = agents
        self.defaults = defaults
        pin = Pin(defaults: defaults)
        self.heartbeats = heartbeats
        self.updates = updates
        self.openSettings = openSettings
        self.checkForUpdates = checkForUpdates
        super.init()
        item.button?.image = .oppi
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentMinSize = NSSize(width: Self.width, height: Self.minimumHeight)
        panel.contentMaxSize = NSSize(width: Self.width, height: .greatestFiniteMagnitude)
        panel.delegate = self
        // Inside a plain view: as the window's own content view, a hosting view takes over its size and shrinks it to fit.
        let content = NSHostingView(rootView: PanelView(agents: agents, updates: updates, pin: pin, openSettings: openSettings, checkForUpdates: checkForUpdates))
        content.sizingOptions = []
        content.autoresizingMask = [.width, .height]
        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.minimumHeight))
        content.frame = container.bounds
        container.addSubview(content)
        panel.contentView = container
        pin.changed = { [weak self] in self?.place() }
        countWaiting()
    }

    func show() {
        place()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Puts a pinned panel back where it was, without taking the keyboard.
    func restore() {
        guard pin.isOn else { return }
        place()
        panel.orderFrontRegardless()
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
            return
        }
        // The click that closes an open panel reaches the icon next, and must not open it again.
        if panel.isVisible {
            panel.orderOut(nil)
        } else if closedAt.timeIntervalSinceNow < -0.3 {
            show()
        }
    }

    // The icon only opens a menu while it has one, so it has one just for this click.
    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        if case let .ready(version) = updates.state {
            menu.addItem(withTitle: "Update to Oppi \(version)", action: #selector(update), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "Check for Updates…", action: #selector(check), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Oppi", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func settings() {
        openSettings()
    }

    @objc private func check() {
        checkForUpdates()
    }

    @objc private func update() {
        updates.install()
    }

    private func place() {
        panel.level = pin.isOn ? .floating : .popUpMenu
        panel.isMovable = pin.isOn
        panel.closesOnEscape = !pin.isOn
        // Only a pinned panel is a window to close or dock. An unpinned one goes at the next click elsewhere.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = !pin.isOn
        }
        if pin.isOn, panel.isVisible {
            rememberPinned()
            return
        }
        if let frame = (pin.isOn ? pinnedFrame : nil) ?? frameUnderIcon {
            panel.setFrame(frame, display: true)
        }
    }

    private var frameUnderIcon: NSRect? {
        guard let icon = item.button?.window?.frame, let screen = item.button?.window?.screen ?? .main else { return nil }
        let room = screen.visibleFrame
        let left = min(max(icon.midX - Self.width / 2, room.minX + Self.margin), room.maxX - Self.width - Self.margin)
        let top = icon.minY - Self.gap
        let height = max(min(preferredHeight(on: screen), top - room.minY - Self.margin), Self.minimumHeight)
        return NSRect(x: left, y: top - height, width: Self.width, height: height)
    }

    /// Where the operator last left it pinned, docked or not, unless a screen has gone and taken it along.
    private var pinnedFrame: NSRect? {
        guard var frame = defaults.string(forKey: Self.pinnedKey).map(NSRectFromString),
              frame.height >= Self.minimumHeight,
              NSScreen.screens.contains(where: { $0.frame.contains(NSPoint(x: frame.minX + Self.width / 2, y: frame.maxY - 1)) })
        else { return nil }
        frame.size.width = Self.width
        return frame
    }

    /// The height the operator last dragged it to, else most of the screen.
    private func preferredHeight(on screen: NSScreen) -> CGFloat {
        let chosen = defaults.double(forKey: Self.heightKey)
        return chosen >= Self.minimumHeight ? chosen : min(screen.visibleFrame.height * 0.85, 1000)
    }

    private func countWaiting() {
        let (waiting, needsLook, state) = withObservationTracking { (agents.waiting, heartbeats.needsLook, updates.state) } onChange: { [weak self] in
            Task { @MainActor in self?.countWaiting() }
        }
        let update: String? = if case let .ready(version) = state { "Oppi \(version) is ready to install." } else { nil }
        item.button?.title = (waiting > 0 ? " \(waiting)" : "") + (needsLook ? " ⚠︎" : "") + (update == nil ? "" : " ↑")
        item.button?.toolTip = needsLook ? "A heartbeat stopped. See Settings, Heartbeat." : update
        item.button?.setAccessibilityLabel("Oppi" + (waiting > 0 ? ", \(waiting) waiting" : "") + (needsLook ? ", a heartbeat stopped" : "") + (update == nil ? "" : ", an update is ready"))
    }

    func windowDidResignKey(_: Notification) {
        guard !pin.isOn else { return }
        closedAt = .now
        panel.orderOut(nil)
    }

    /// Closing a pinned panel also unpins it, so the icon opens it in its usual place again.
    func windowShouldClose(_: NSWindow) -> Bool {
        panel.orderOut(nil)
        pin.isOn = false
        return false
    }

    func windowDidChangeOcclusionState(_: Notification) {
        agents.isShown = panel.occlusionState.contains(.visible)
    }

    func windowDidMove(_: Notification) { rememberPinned() }
    func windowDidResize(_: Notification) { rememberPinned() }

    func windowDidEndLiveResize(_: Notification) {
        if !pin.isOn { defaults.set(panel.frame.height, forKey: Self.heightKey) }
    }

    private func rememberPinned() {
        if pin.isOn, panel.isVisible { defaults.set(NSStringFromRect(panel.frame), forKey: Self.pinnedKey) }
    }
}

/// Whether the panel stays open, kept between launches.
@MainActor
@Observable
final class Pin {
    private static let key = "pinned"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var changed: () -> Void = {}
    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Self.key)
            changed()
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
    }
}

/// A panel that doesn't activate its app still takes the keyboard.
private final class KeyPanel: NSPanel {
    /// A docked panel stays put when Escape is pressed once too often.
    var closesOnEscape = true

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_: Any?) {
        if closesOnEscape { performClose(nil) }
    }

    // The system's own does nothing while the close button is hidden.
    override func performClose(_: Any?) {
        _ = delegate?.windowShouldClose?(self)
    }
}

private extension NSImage {
    /// An octopus, drawn as a template so the menu bar colors it.
    static let oppi: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let head = NSBezierPath(ovalIn: NSRect(x: 3.5, y: 6, width: 11, height: 11))
            for eye in [6.4, 9.8] {
                head.append(NSBezierPath(ovalIn: NSRect(x: eye, y: 9.6, width: 1.8, height: 2.4)))
            }
            head.windingRule = .evenOdd
            head.fill()
            for (from, to) in [(4.8, 1.6), (7.4, 6.0), (10.6, 12.0), (13.2, 16.4)] {
                let arm = NSBezierPath()
                arm.move(to: NSPoint(x: from, y: 8))
                arm.curve(to: NSPoint(x: to, y: 2), controlPoint1: NSPoint(x: from, y: 4), controlPoint2: NSPoint(x: to, y: 5))
                arm.lineWidth = 1.9
                arm.lineCapStyle = .round
                arm.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()
}
