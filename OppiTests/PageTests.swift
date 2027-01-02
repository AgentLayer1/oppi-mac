import Foundation
import Network
import Testing
import WebKit
@testable import Oppi

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PageTests {
    /// A plugin whose page answers with the number it was handed, and a home whose own page and script say otherwise.
    private func page(_ html: String, protocol version: Int = 1) throws -> (AgentPage, Plugin, Fixture) {
        let fixture = try Fixture()
        let folder = fixture.root.appending(path: "plugin")
        try FileManager.default.createDirectory(at: folder.appending(path: ".claude-plugin"), withIntermediateDirectories: true)
        try Data(#"{"name":"agentlayer"}"#.utf8).write(to: folder.appending(path: ".claude-plugin/plugin.json"))
        try Data(html.utf8).write(to: folder.appending(path: "page.html"))
        let bun = folder.appending(path: "bun")
        let script = """
        #!/bin/sh
        case "$*" in
        *" ping") printf '{"ok":true,"home":"%s","protocol":\(version)}' "$AGENT_HOME" ;;
        *"sidebar page") /bin/cat page.html ;;
        *"sidebar act "*) printf '{"status":"applied","line":"%s"}' "$7" ;;
        esac
        """
        try Data(script.utf8).write(to: bun)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bun.path)
        try fixture.write(".state/cache/sidebar/data.json", #"{"name":"Ada","emoji":"🦊","count":3}"#)
        try fixture.write("dashboard.sidebar.html", "<!doctype html><script>window.agentPanel = { show: () => 99 }</script>")
        return (AgentPage(home: fixture.home), Plugin(folder: folder, bun: bun.path), fixture)
    }

    private func settle(_ page: AgentPage, _ plugin: Plugin, until done: () -> Bool) async throws {
        for _ in 0 ..< 60 where !done() {
            await page.refresh(from: plugin)
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(done(), "\(page.problem ?? "the page never got there")")
    }

    private static let html = """
    <!doctype html><script>
    window.agentPanel = { show: (entry) => entry.count };
    window.send = (line) => webkit.messageHandlers.oppi.postMessage(line);
    </script>
    """

    @Test func thePageIsThePluginsAndTheHomesDataIsOnlyHandedToIt() async throws {
        let (page, plugin, fixture) = try page(Self.html)
        try await settle(page, plugin) { page.waiting > 0 }
        #expect(page.waiting == 3)
        #expect(page.label == AgentLabel(name: "Ada", emoji: "🦊"))
        try fixture.write(".state/cache/sidebar/data.json", #"{"name":"Ada","count":5}"#)
        try await settle(page, plugin) { page.waiting == 5 }
        #expect(page.waiting == 5)
        #expect(page.problem == nil)
    }

    @Test func aClicksLineReachesThePluginAndItsAnswerThePage() async throws {
        let (page, plugin, _) = try page(Self.html)
        try await settle(page, plugin) { page.waiting > 0 }
        let answer = try await page.view.callAsyncJavaScript("return (await send('open x; y')).line", contentWorld: .page)
        #expect(answer as? String == "open x; y")
    }

    private static let desk = """
    <!doctype html><script>
    window.agentPanel = { show: (entry) => entry.count, showAll: (agents) => {
        window.homes = agents.map((agent) => agent.home);
        return agents.reduce((sum, { entry }) => sum + entry.count, 0);
    } };
    window.send = (line, home) => webkit.messageHandlers.oppi.postMessage(home ? { line, home } : line);
    </script>
    """

    @Test func everyAgentsInboxIsOnePageAndAClickGoesToTheHomeItCameFrom() async throws {
        let (own, plugin, first) = try page(Self.desk)
        let second = try Fixture()
        try second.write(".state/cache/sidebar/data.json", #"{"name":"Nova","count":4}"#)
        #expect(AgentPage(deskFor: [first.home]) == nil)
        let desk = try #require(AgentPage(deskFor: [first.home, second.home]))
        // The stand-in plugin answers a click with the home it ran in.
        let script = try String(contentsOfFile: plugin.bun, encoding: .utf8).replacing(#""line":"%s"}' "$7""#, with: #""line":"%s"}' "$AGENT_HOME""#)
        try script.write(toFile: plugin.bun, atomically: false, encoding: .utf8)
        try await settle(desk, plugin) { desk.waiting > 0 }
        #expect(desk.waiting == 7)
        #expect(desk.label.name == "All")
        #expect(desk.id != own.id)

        func answer(_ call: String) async throws -> String? {
            try await desk.view.callAsyncJavaScript("try { return (await \(call)).line } catch (error) { return 'refused' }", contentWorld: .page) as? String
        }
        #expect(try await answer("send('x', '\(second.home.id.uuidString)')") == second.home.folder.path)
        #expect(try await answer("send('x')") == "refused", "a click with no home runs nowhere")
        #expect(try await answer("send('x', '\(UUID().uuidString)')") == "refused", "nor one for a home it doesn't show")
    }

    @Test func oneAgentThatCantBeReadTakesNobodyElsesInboxAway() async throws {
        let (_, plugin, first) = try page(Self.desk)
        let second = try Fixture()
        try second.write(".state/cache/sidebar/data.json", #"{"name":"Nova","count":4}"#)
        // The first one still answers, and can't bring the page.
        let script = try String(contentsOfFile: plugin.bun, encoding: .utf8).replacing(#"*"sidebar page") /bin"#, with: #"*"sidebar page") [ -f "$AGENT_HOME/.state/cache/sidebar/data.json" ] && /bin"#)
        try script.write(toFile: plugin.bun, atomically: false, encoding: .utf8)
        try FileManager.default.removeItem(at: first.home.feed)
        let desk = try #require(AgentPage(deskFor: [first.home, second.home]))
        try await settle(desk, plugin) { desk.waiting == 4 }
        let refused = try await desk.view.callAsyncJavaScript(
            "try { await send('x', '\(first.home.id.uuidString)'); return false } catch { return true }", contentWorld: .page
        )
        #expect(refused as? Bool == true, "nor does a click run for an agent the page doesn't show")
    }

    @Test func aPluginFromBeforeTheSharedInboxGetsNoTabForIt() async throws {
        let (_, plugin, fixture) = try page(Self.html)
        let desk = try #require(AgentPage(deskFor: [fixture.home, Fixture().home]))
        try await settle(desk, plugin) { !desk.isSupported }
        #expect(desk.waiting == 0)
        try Data(Self.desk.utf8).write(to: plugin.folder.appending(path: "page.html"))
        desk.reload()
        try await settle(desk, plugin) { desk.isSupported }
    }

    @Test func thePageCantLeaveOrReachTheNetwork() async throws {
        let server = try await Server()
        let reach = """
        const ask = 'https://127.0.0.1:\(server.port)/';
        new Image().src = ask + 'image';
        const script = document.createElement('script');
        script.src = ask + 'script';
        document.documentElement.append(script);
        try { new WebSocket('wss://127.0.0.1:\(server.port)/'); } catch {}
        await Promise.race([fetch(ask).catch(() => {}), new Promise((done) => setTimeout(done, 1000))]);
        """

        let (page, plugin, _) = try page(Self.html)
        try await settle(page, plugin) { page.waiting > 0 }
        _ = try await page.view.callAsyncJavaScript(reach + "location.href = ask;", contentWorld: .page)
        try await Task.sleep(for: .milliseconds(500))
        #expect(await server.visits == 0)
        #expect(page.view.url?.path == page.home?.page.path)

        let open = WKWebView()
        open.loadHTMLString(Self.html, baseURL: page.home?.page)
        while open.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        _ = try await open.callAsyncJavaScript(reach, contentWorld: .page)
        for _ in 0 ..< 50 where await server.visits == 0 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(await server.visits > 0, "the same page without the block gets through, so the count means something")
    }

    @Test func aPluginThatSpeaksAnotherVersionSaysWhichSideToUpdate() async throws {
        let (page, plugin, _) = try page(Self.html, protocol: 2)
        try await settle(page, plugin) { page.problem != nil }
        #expect(page.problem == "Update Oppi: the plugin is newer.")
    }
}

/// Counts the connections made to it, and answers none.
private actor Server {
    private(set) var visits = 0
    nonisolated let port: UInt16
    private let listener: NWListener

    init() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let (connections, arrived) = AsyncStream.makeStream(of: Void.self)
        listener.newConnectionHandler = {
            $0.cancel()
            arrived.yield()
        }
        port = await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume(returning: listener.port?.rawValue ?? 0) } }
            listener.start(queue: .global())
        }
        self.listener = listener
        Task { for await _ in connections { visited() } }
    }

    private func visited() { visits += 1 }
}
