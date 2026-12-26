import EventKit

/// The only code that touches the Mac's calendar. macOS has no read-only permission, so reading and nothing else is a promise this file keeps.
actor CalendarReader {
    enum Access {
        case allowed, notAsked, refused
    }

    private let store = EKEventStore()

    /// Being allowed only to add events counts as refused: it shows none.
    static var access: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        default: .refused
        }
    }

    /// Shows macOS's own question, once ever. A store used before the answer stays empty until it is reset.
    func askPermission() async throws {
        if try await store.requestFullAccessToEvents() { store.reset() }
    }
}
