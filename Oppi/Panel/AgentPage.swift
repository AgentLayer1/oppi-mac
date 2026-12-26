import AppKit
import Observation
import WebKit

/// One agent's sidebar.
///
/// An agent can write any file in its home, so nothing in the home runs here. The page comes from the plugin's folder,
/// and the agent's data goes in as values the page only draws.
@MainActor
@Observable
final class AgentPage: NSObject, Identifiable {
    nonisolated let home: AgentHome
    private(set) var label: AgentLabel
    /// How many items the page says wait for the operator.
    private(set) var waiting = 0
    var problem: String?

    @ObservationIgnored let view: WKWebView
    @ObservationIgnored private var plugin: Plugin?
    @ObservationIgnored private var pageVersion: Date?
    /// A load that failed starts two programs each time it is tried, so it waits before trying again.
    @ObservationIgnored private var retryAt = ContinuousClock.now
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var drawn: (data: Stamp, at: ContinuousClock.Instant)?

    nonisolated var id: AgentHome.ID { home.id }

    init(home: AgentHome) {
        self.home = home
        label = .read(for: home)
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
            let version = plugin.version
            if pageVersion == nil || pageVersion != version {
                guard retryAt <= .now else { return }
                retryAt = .now + .seconds(30)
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

    private func load(_ plugin: Plugin) async throws {
        try await plugin.check(home)
        let page = try await plugin.page(for: home)
        let block = try await Self.noNetwork()
        view.configuration.userContentController.removeAllContentRuleLists()
        view.configuration.userContentController.add(block)
        isReady = false
        drawn = nil
        view.loadHTMLString(page, baseURL: home.page)
    }

    // Drawn again after a while even when nothing changed: a Later item comes back and a heartbeat goes stale with time alone.
    private func draw(redrawAfter: Duration = .zero) async throws {
        let stamp = Stamp(home)
        if let drawn, drawn.data == stamp, drawn.at.duration(to: .now) < redrawAfter { return }
        guard let feed = try? Data(contentsOf: home.feed), let entry = try? JSONSerialization.jsonObject(with: feed) else {
            // Loading the page again also has the plugin write the data again, or say what is wrong with the home.
            waiting = 0
            pageVersion = nil
            throw Refusal("\(label.name)'s data isn't there.")
        }
        let heartbeat = (try? Data(contentsOf: home.heartbeatView)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let answer = try await view.callAsyncJavaScript(
            "return window.agentPanel.show(entry, heartbeat)",
            arguments: ["entry": entry, "heartbeat": heartbeat ?? NSNull()],
            contentWorld: .page
        )
        waiting = answer as? Int ?? 0
        label = (try? JSONDecoder().decode(AgentLabel.self, from: feed)) ?? label
        drawn = (stamp, .now)
    }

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
        guard message.frameInfo.isMainFrame, let line = message.body as? String, let plugin else {
            return (nil, "Oppi can't run that.")
        }
        let answer = await plugin.act(on: line, in: home)
        drawn = nil
        try? await draw()
        return (["status": answer.status, "line": answer.line], nil)
    }
}

extension AgentPage: WKNavigationDelegate, WKUIDelegate {
    /// Only the page itself ever loads here.
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .other && action.request.url?.path == home.page.path && !isReady ? .allow : .cancel
    }

    func webView(_: WKWebView, didFinish _: WKNavigation?) {
        isReady = true
        Task { try? await draw() }
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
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
