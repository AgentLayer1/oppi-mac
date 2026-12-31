#if DEBUG
    import AppKit
    import ScreenCaptureKit
    import WebKit

    /// The app photographing its own windows, with made-up agents, in dark and in light. `Scripts/screenshots.sh` runs it.
    ///
    /// macOS lets an app capture its own windows with no permission, so these are the real pixels. Preferences of its own
    /// keep the operator's agents out of the pictures, and it leaves the Oppi they have open alone.
    @MainActor
    final class Screenshots: NSObject, NSApplicationDelegate {
        private static let suite = "one.agentlayer.oppi.screenshots"
        /// Each picture: the sections of the page that start open, and the page's own key that is pressed, if any.
        private static let views = [
            ("panel", ["work", "inbox", "recent"], ""),
            ("jobs", ["work", "inbox"], "2"),
            ("projects", ["work", "inbox"], "3"),
            ("reports", ["inbox"], "4"),
            ("recent", ["inbox"], "5"),
        ]
        private static let looks = [(NSAppearance.Name.darkAqua, ""), (.aqua, "-light")]
        private static let height: CGFloat = 860
        /// Set side by side in one wide picture, `overview`.
        private static let overview = ["jobs", "panel", "reports"]

        private static let family = CalendarChoice(id: "Family", title: "Family", account: "iCloud")
        private static let calendar = CalendarSource(access: { .allowed }, ask: {}, read: { _, _ in
            let names = [("Family", "iCloud"), ("Home", "iCloud"), ("Work", "Google"), ("Holidays", "Other")]
            return CalendarReading(calendars: names.map { CalendarChoice(id: $0.0, title: $0.0, account: $0.1) }, candidates: [])
        })

        private let agentsFolder: URL
        private let plugin: URL
        private let pictures: URL
        private var taken: [String: CGImage] = [:]

        /// `screenshots <agents folder> <plugin folder> <pictures folder>`, else nil.
        init?(_ arguments: [String]) {
            guard arguments.count >= 5, arguments[1] == "screenshots" else { return nil }
            agentsFolder = URL(filePath: arguments[2])
            plugin = URL(filePath: arguments[3])
            pictures = URL(filePath: arguments[4])
        }

        func applicationDidFinishLaunching(_: Notification) {
            Task {
                do {
                    try await take()
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                    exit(1)
                }
            }
        }

        private func take() async throws {
            guard let defaults = UserDefaults(suiteName: Self.suite) else { throw Refusal("No preferences to use.") }
            defer { defaults.removePersistentDomain(forName: Self.suite) }
            let homes = ["Oppi", "Nova", "Scout"].enumerated().map { index, name in
                AgentHome(id: UUID(), folder: agentsFolder.appending(path: name), heartbeat: HeartbeatSettings(isOn: index < 2, engine: index == 1 ? .checks : .claude), calendars: index == 0 ? [Self.family] : nil)
            }
            Configuration(homes: homes, pluginFolder: plugin).save(to: defaults)
            defaults.set(Self.height, forKey: PanelController.heightKey)

            let agents = Agents(defaults: defaults)
            let heartbeats = Heartbeats(agents: agents, states: [homes[0].id: .working(since: Date(timeIntervalSince1970: 1_800_000_000)), homes[1].id: .checking])
            let updates = Updates()
            updates.isAutomatic = true
            let settings = SettingsWindow(agents: agents, heartbeats: heartbeats, calendars: Calendars(agents: agents, source: Self.calendar, defaults: defaults), updates: updates)
            let panel = PanelController(agents: agents, heartbeats: heartbeats, updates: updates, defaults: defaults, openSettings: settings.show) {}
            try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)

            // The icon takes a moment to get its place in the menu bar, which the panel hangs from.
            try await Task.sleep(for: .seconds(1))
            panel.window.ignoresMouseEvents = true
            panel.show()
            agents.start()
            try await waitForItems(in: agents)
            for (name, sections, key) in Self.views {
                try await open(sections, press: key, in: agents)
                try await save(panel.window, as: name)
            }
            for (_, suffix) in Self.looks {
                try write(Self.floating(Self.overview.compactMap { taken[$0 + suffix] }), as: "overview" + suffix)
            }
            updates.found("1.1", isWaiting: true) { _ in }
            try await open(["work", "inbox"], press: "", in: agents)
            try await save(panel.window, as: "update")
            updates.showUpdateNotFoundWithError(Refusal("None.")) {}
            settings.window.ignoresMouseEvents = true
            // An app with no Dock icon isn't brought to the front on its own word, and its window then looks inactive.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            settings.show()
            for (index, section) in settings.tabs.tabViewItems.enumerated() {
                settings.tabs.selectedTabViewItemIndex = index
                try await save(settings.window, as: "settings-\(section.label.lowercased())")
            }
        }

        private func waitForItems(in agents: Agents) async throws {
            for _ in 0 ..< 60 {
                if agents.pages.prefix(2).allSatisfy({ $0.waiting > 0 }) { return }
                try await Task.sleep(for: .milliseconds(500))
            }
            throw Refusal(agents.pages.compactMap(\.problem).first ?? "The agents' pages never loaded.")
        }

        private func open(_ sections: [String], press key: String, in agents: Agents) async throws {
            _ = try await agents.current?.view.callAsyncJavaScript(
                """
                state.open = new Set(sections);
                state.work = 'priorities';
                draw();
                desk.scrollTop = 0;
                if (key) { document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true })); }
                document.activeElement.blur();
                """,
                arguments: ["sections": sections, "key": key],
                contentWorld: .page
            )
        }

        private func save(_ window: NSWindow, as name: String) async throws {
            for (appearance, suffix) in Self.looks {
                NSApp.appearance = NSAppearance(named: appearance)
                // Long enough for the page's own movement, and the window's, to finish.
                try await Task.sleep(for: .milliseconds(900))
                try await capture(window, as: name + suffix)
            }
        }

        private func capture(_ window: NSWindow, as name: String) async throws {
            let shown = try await SCShareableContent.currentProcess.windows
            guard let found = shown.first(where: { Int($0.windowID) == window.windowNumber }) else {
                throw Refusal("The window for \(name) isn't on screen. Leave the Mac alone while the pictures are taken.")
            }
            let setup = SCStreamConfiguration()
            setup.width = Int(window.frame.width * 2)
            setup.height = Int(window.frame.height * 2)
            setup.captureResolution = .best
            setup.ignoreShadowsSingleWindow = true
            setup.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: found), configuration: setup)
            taken[name] = image
            try write(Self.floating([image]), as: name)
        }

        private func write(_ image: CGImage?, as name: String) throws {
            guard let png = image.flatMap({ NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }) else {
                throw Refusal("\(name) couldn't be saved.")
            }
            let file = pictures.appending(path: "\(name).png")
            try png.write(to: file)
            print(file.path)
        }

        /// The windows in a row, each with a soft shadow round it, on nothing, so they sit on any page.
        private static func floating(_ windows: [CGImage]) -> CGImage? {
            let margin = 96
            let width = windows.map(\.width).reduce(margin) { $0 + $1 + margin }
            guard let canvas = CGContext(
                data: nil, width: width, height: (windows.map(\.height).max() ?? 0) + margin * 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            canvas.setShadow(offset: CGSize(width: 0, height: -20), blur: 64, color: CGColor(gray: 0, alpha: 0.35))
            var left = margin
            for window in windows {
                canvas.draw(window, in: CGRect(x: left, y: margin, width: window.width, height: window.height))
                left += window.width + margin
            }
            return canvas.makeImage()
        }
    }
#endif
