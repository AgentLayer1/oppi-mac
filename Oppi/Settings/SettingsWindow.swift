import AppKit
import SwiftUI

/// The settings in the system's own layout: its sections in the window's toolbar.
@MainActor
final class SettingsWindow {
    private static let size = NSSize(width: 520, height: 340)
    let window: NSWindow
    let tabs = NSTabViewController()

    init(agents: Agents, heartbeats: Heartbeats, calendars: Calendars, updates: Updates) {
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(Self.section("Agents", "person.2", AgentSettings(agents: agents)))
        tabs.addTabViewItem(Self.section("Heartbeat", "waveform.path.ecg", HeartbeatSettingsView(agents: agents, heartbeats: heartbeats)))
        tabs.addTabViewItem(Self.section("Calendar", "calendar", CalendarSettingsView(agents: agents, calendars: calendars)))
        tabs.addTabViewItem(Self.section("Notifications", "bell", NotificationSettings(agents: agents)))
        tabs.addTabViewItem(Self.section("Workstation", "macwindow", WorkstationSettings(agents: agents)))
        tabs.addTabViewItem(Self.section("General", "gearshape", GeneralSettings(agents: agents, updates: updates)))
        window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.setContentSize(Self.size)
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// General, which says how the check went.
    func showUpdates() {
        tabs.selectedTabViewItemIndex = tabs.tabViewItems.count - 1
        show()
    }

    private static func section(_ title: String, _ symbol: String, _ content: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: content.frame(width: size.width, height: size.height))
        controller.preferredContentSize = size
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }
}
