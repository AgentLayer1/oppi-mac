import Foundation
import UserNotifications

/// Something an agent tells the operator, as a Mac notification under Oppi's name. The plugin alone decides what is worth
/// one, and how many a day.
struct Notice: Equatable, Sendable {
    private static let homeKey = "home"

    let home: AgentHome.ID
    let title: String
    let body: String

    /// The words can come from anywhere the agent reads, so they are one short line each.
    init(home: AgentHome, title: String, body: String) throws {
        self.home = home.id
        self.title = Self.line(title, 80)
        self.body = Self.line(body, 200)
        guard !self.title.isEmpty else { throw Refusal("There's nothing to say.") }
    }

    private static func line(_ text: String, _ limit: Int) -> String {
        let words = text.components(separatedBy: .controlCharacters.union(.whitespacesAndNewlines)).filter { !$0.isEmpty }
        let whole = words.joined(separator: " ")
        return whole.count <= limit ? whole : whole.prefix(limit - 1) + "…"
    }

    /// Asked once, when the first heartbeat is on, since that is what sends them.
    static func askPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
    }

    /// Throws while the operator hasn't been asked, so the plugin shows its own. Once they said no, it stays quiet instead:
    /// falling back then would go round their answer.
    func show() async throws {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: throw Refusal("Oppi hasn't been allowed notifications yet.")
        case .denied: return
        default: break
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = home.uuidString
        content.userInfo = [Self.homeKey: home.uuidString]
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// The agent a clicked notification came from.
    static func home(of response: UNNotificationResponse) -> AgentHome.ID? {
        (response.notification.request.content.userInfo[homeKey] as? String).flatMap(UUID.init)
    }
}
