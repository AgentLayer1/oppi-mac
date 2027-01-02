import AppKit
import Observation
import WebKit

/// One agent's sidebar, or every agent's inbox and tasks in one.
///
/// An agent can write any file in its home, so nothing in the home runs here. The page comes from the plugin's folder,
/// and the agent's data goes in as values the page only draws.
@MainActor
@Observable
final class AgentPage: NSObject, Identifiable {
    /// The agent whose page it is; nil for the one that shows every agent's inbox and tasks.
    nonisolated let home: AgentHome?
    /// The agents it shows together; empty for one agent's own page. Each one's data is only drawn here,
    /// beside the others', and a click goes to the home it came from: nothing passes from one to another.
    nonisolated let everyone: [AgentHome]
    /// False when the plugin is from before its page could show several agents.
    private(set) var isSupported = true
    private(set) var label: AgentLabel
    /// How many items the page says wait for the operator.
    private(set) var waiting = 0
    var problem: String?
    /// Until the page is drawn WebKit shows white, whatever the appearance, so the panel covers it.
    private(set) var isBlank = true

    @ObservationIgnored let view: WKWebView
    @ObservationIgnored private var plugin: Plugin?
    @ObservationIgnored private var pageVersion: Date?
    /// The home the plugin's page was loaded through.
    @ObservationIgnored private var source: AgentHome?
    /// The agents drawn now: a click counts only for one of these.
    @ObservationIgnored private var shown: [AgentHome] = []
    /// A load that failed starts two programs each time it is tried, so it waits before trying again.
    @ObservationIgnored private var retryAt = ContinuousClock.now
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var drawn: (data: [Stamp], at: ContinuousClock.Instant)?

    nonisolated static let deskID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
    nonisolated var id: AgentHome.ID { home?.id ?? Self.deskID }

    /// Nil with fewer than two agents, when the one page already shows everything.
    convenience init?(deskFor homes: [AgentHome]) {
        guard homes.count > 1 else { return nil }
        self.init(nil, everyone: homes, label: AgentLabel(name: "All"))
    }

    convenience init(home: AgentHome) {
        self.init(home, everyone: [], label: .read(for: home))
    }

    private init(_ home: AgentHome?, everyone: [AgentHome], label: AgentLabel) {
        self.home = home
        self.everyone = everyone
        self.label = label
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.preferences.javaScriptCanOpenWindowsAutomatically = false
        setup.userContentController.addUserScript(WKUserScript(
            source: "document.documentElement.style.setProperty('--app-header', '\(Int(PanelView.headerHeight))px')",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        view = WKWebView(frame: .zero, configuration: setup)
        super.init()
        setup.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "oppi")
        view.navigationDelegate = self
        view.uiDelegate = self
        view.underPageBackgroundColor = .clear
        #if DEBUG
            view.isInspectable = true
        #endif
    }

    /// Lets go of the web view, which otherwise keeps its message handler, and so this page, for good.
    func close() {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    func reload() {
        pageVersion = nil
        retryAt = .now
    }

    /// Loads the page when it is missing or the plugin changed, then draws the agent's data when that changed.
    func refresh(from plugin: Plugin, redrawAfter: Duration = .seconds(60)) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            if !isLoaded(from: plugin) {
                guard retryAt <= .now else { return }
                retryAt = .now + .seconds(30)
                let version = plugin.version
                try await load(plugin)
                pageVersion = version
            }
            // A click goes to the plugin that made the page, never to one that was turned down.
            self.plugin = plugin
            guard isReady else { return }
            try await draw(redrawAfter: redrawAfter)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    func isLoaded(from plugin: Plugin) -> Bool {
        pageVersion != nil && pageVersion == plugin.version
    }

    private func load(_ plugin: Plugin) async throws {
        let (source, page) = try await page(from: plugin)
        let block = try await Self.noNetwork()
        view.configuration.userContentController.removeAllContentRuleLists()
        view.configuration.userContentController.add(block)
        isReady = false
        isBlank = true
        drawn = nil
        self.source = source
        view.loadHTMLString(page, baseURL: source.page)
    }

    /// The page is the plugin's, the same through any home, so for every agent's the first that answers will do.
    private func page(from plugin: Plugin) async throws -> (AgentHome, String) {
        var refusal: any Error = Refusal("There's no agent to show.")
        for home in home.map({ [$0] }) ?? everyone {
            do {
                try await plugin.check(home)
                return try await (home, plugin.page(for: home))
            } catch {
                refusal = error
            }
        }
        throw refusal
    }

    // Drawn again after a while even when nothing changed: a Later item comes back and a heartbeat goes stale with time alone.
    private func draw(redrawAfter: Duration = .zero) async throws {
        guard let home else { return try await drawEveryone(redrawAfter: redrawAfter) }
        let stamp = [Stamp(home)]
        if let drawn, drawn.data == stamp, drawn.at.duration(to: .now) < redrawAfter { return }
        guard let feed = try? Data(contentsOf: home.feed), let entry = Self.json(feed) else {
            // Loading the page again also has the plugin write the data again, or say what is wrong with the home.
            waiting = 0
            pageVersion = nil
            throw Refusal("\(label.name)'s data isn't there.")
        }
        let heartbeat = Self.json(at: home.heartbeatView)
        let answer = try await view.callAsyncJavaScript(
            "return window.agentPanel.show(entry, heartbeat)",
            arguments: ["entry": entry, "heartbeat": heartbeat ?? NSNull()],
            contentWorld: .page
        )
        waiting = answer as? Int ?? 0
        label = (try? JSONDecoder().decode(AgentLabel.self, from: feed)) ?? label
        drawn = (stamp, .now)
    }

    /// An agent whose data isn't there is left out: its own page says what is wrong.
    private func drawEveryone(redrawAfter: Duration) async throws {
        let stamp = everyone.map(Stamp.init)
        if let drawn, drawn.data == stamp, drawn.at.duration(to: .now) < redrawAfter { return }
        let found = everyone.compactMap { home in Self.json(at: home.feed).map { (home, $0) } }
        let agents = found.map { home, entry in
            ["home": home.id.uuidString, "entry": entry, "heartbeat": Self.json(at: home.heartbeatView) ?? NSNull()]
        }
        let answer = try await view.callAsyncJavaScript(
            "return window.agentPanel.showAll ? window.agentPanel.showAll(agents) : null",
            arguments: ["agents": agents],
            contentWorld: .page
        )
        shown = found.map(\.0)
        isSupported = answer is Int
        waiting = answer as? Int ?? 0
        drawn = (stamp, .now)
        if found.isEmpty { throw Refusal("No agent's data is there.") }
    }

    private static func json(_ data: Data) -> Any? { try? JSONSerialization.jsonObject(with: data) }
    private static func json(at file: URL) -> Any? { (try? Data(contentsOf: file)).flatMap(json) }

    private static func noNetwork() async throws -> WKContentRuleList {
        let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "no-network", encodedContentRuleList: rules) else {
            throw Refusal("macOS didn't set up the page's network block.")
        }
        return list
    }

    /// When the files the page draws last changed.
    private struct Stamp: Equatable {
        let feed: Date?
        let heartbeat: Date?

        init(_ home: AgentHome) {
            feed = home.feed.modified
            heartbeat = home.heartbeatView.modified
        }
    }
}

extension AgentPage: WKScriptMessageHandlerWithReply {
    /// A click's line, handed to the plugin unread: it alone knows what a line may say.
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let (line, home) = click(in: message.body), let plugin else {
            return (nil, "Oppi can't run that.")
        }
        let answer = await plugin.act(on: line, in: home)
        drawn = nil
        try? await draw()
        return (["status": answer.status, "line": answer.line], nil)
    }

    /// One agent's page sends the line alone. The page of them all also says whose it is, and only one it shows counts.
    private func click(in body: Any) -> (line: String, home: AgentHome)? {
        if let home {
            return (body as? String).map { ($0, home) }
        }
        guard let click = body as? [String: Any], let line = click["line"] as? String, let id = click["home"] as? String else { return nil }
        return shown.first { $0.id.uuidString == id }.map { (line, $0) }
    }
}

extension AgentPage: WKNavigationDelegate, WKUIDelegate {
    /// Only the page itself ever loads here.
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .other && action.request.url?.path == source?.page.path && !isReady ? .allow : .cancel
    }

    func webView(_: WKWebView, didFinish _: WKNavigation?) {
        isReady = true
        Task {
            try? await draw()
            isBlank = false
        }
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        isBlank = true
        reload()
    }

    /// A web link opens in the operator's browser. WebKit asks only after a real click.
    func webView(_: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.isWeb {
            NSWorkspace.shared.open(url)
        }
        return nil
    }
}

extension URL {
    var isWeb: Bool { ["https", "http"].contains(scheme?.lowercased()) }

    /// When the file last changed, read from disk each time: a URL keeps the first answer it got.
    var modified: Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// The path as a person writes it.
    var tilde: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
