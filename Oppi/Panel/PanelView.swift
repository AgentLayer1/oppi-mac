import SwiftUI

struct PanelView: View {
    /// How far down the page starts. The tabs are centered on the title bar, level with a pinned panel's buttons.
    static let headerHeight: CGFloat = 36
    private static let titleBarHeight: CGFloat = 32
    /// Room for the window's own buttons, which a pinned panel shows.
    private static let buttonsWidth: CGFloat = 78

    let agents: Agents
    let updates: Updates
    @Bindable var pin: Pin
    let openSettings: () -> Void
    let checkForUpdates: () -> Void

    var body: some View {
        // The page runs to the top and keeps clear of the header itself, so the two share one background.
        ZStack(alignment: .top) {
            if let page = agents.current {
                PageView(page: page, openSettings: openSettings)
            } else {
                ContentUnavailableView {
                    Label("No agents yet", systemImage: "person.crop.circle.badge.plus")
                } actions: {
                    Button("Add an Agent…", action: openSettings)
                }
                .frame(maxHeight: .infinity)
            }
            header
        }
        .ignoresSafeArea()
        .background(.background)
    }

    private var header: some View {
        HStack(spacing: 4) {
            if agents.pages.count > 1 {
                ViewThatFits(in: .horizontal) {
                    tabs(named: true)
                    tabs(named: false)
                }
            }
            Spacer(minLength: 0)
            UpdateButton(updates: updates)
            Menu("Oppi", systemImage: "gearshape") {
                Button("Settings…", action: openSettings).keyboardShortcut(",")
                Button("Check for Updates…", action: checkForUpdates)
                Divider()
                Button("Quit Oppi") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            Toggle("Keep open", systemImage: pin.isOn ? "pin.fill" : "pin", isOn: $pin.isOn)
                .toggleStyle(.button)
                .help(pin.isOn ? "Close when you click elsewhere" : "Keep open")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.leading, pin.isOn ? Self.buttonsWidth : 10)
        .padding(.trailing, 10)
        .frame(height: Self.titleBarHeight)
        .contentShape(.rect)
        .gesture(WindowDragGesture(), isEnabled: pin.isOn)
    }

    /// Every tab, or when they don't all fit, only the selected one by name.
    private func tabs(named isNamed: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(agents.tabs) { page in
                let isSelected = page.id == agents.current?.id
                AgentTab(page: page, waiting: page.home == nil ? agents.waiting : page.waiting, isSelected: isSelected, isNamed: isNamed || isSelected) { agents.selected = page.id }
            }
        }
    }
}

private struct AgentTab: View {
    let page: AgentPage
    let waiting: Int
    let isSelected: Bool
    let isNamed: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 4) {
                if isEveryone {
                    // The page's own mark for it, as `agents` in the plugin's icons.js draws it.
                    Image(systemName: "circle.hexagongrid.fill")
                        .foregroundStyle(Self.violet)
                }
                if isNamed || !isEveryone {
                    Text(title)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .lineLimit(1)
                        .fixedSize()
                }
                if waiting > 0 {
                    Text(waiting, format: .number)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .capsule)
            .contentShape(.capsule)
        }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The page's accent, light and dark.
    private static let violet = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.69, green: 0.64, blue: 0.94, alpha: 1)
            : NSColor(red: 0.40, green: 0.33, blue: 0.71, alpha: 1)
    })

    private var isEveryone: Bool { page.home == nil }
    private var name: String { isEveryone ? "All agents" : page.label.name }

    private var title: String {
        isNamed ? page.label.title : page.label.emoji ?? page.label.name
    }
}

private struct PageView: View {
    let page: AgentPage
    let openSettings: () -> Void

    var body: some View {
        WebView(view: page.view)
            .overlay {
                Rectangle()
                    .fill(.background)
                    .opacity(page.isBlank ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: page.isBlank)
                    .allowsHitTesting(false)
                    .id(page.id)
            }
            .overlay(alignment: .bottom) {
                if let problem = page.problem {
                    HStack {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Settings…", action: openSettings)
                    }
                    .font(.callout)
                    .padding(10)
                    .background(.regularMaterial)
                }
            }
    }
}

/// Shows the selected agent's own web view. The others stay alive off screen.
private struct WebView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ container: NSView, context _: Context) {
        guard view.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
    }
}
