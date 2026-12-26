import EventKit

/// The only code that touches the Mac's calendar. macOS has no read-only permission, so reading and nothing else is a
/// promise this file keeps, and a test holds it to that.
actor CalendarReader {
    /// Posted when anything in the calendar changed, while a store exists.
    static let changed = Notification.Name.EKEventStoreChanged

    private lazy var store = EKEventStore()

    /// Being allowed only to add events counts as refused: it shows none.
    static var access: CalendarAccess {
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

    /// Every calendar there is, and what is in the ones asked for.
    func read(_ window: DateInterval, of ids: Set<CalendarChoice.ID>) throws -> CalendarReading {
        let calendars = store.calendars(for: .event)
        guard !calendars.isEmpty else { throw Refusal("macOS listed no calendars.") }
        let asked = calendars.filter { ids.contains($0.calendarIdentifier) }
        // macOS takes an empty list to mean every calendar.
        let events = asked.isEmpty ? [] : store.events(matching: store.predicateForEvents(withStart: window.start, end: window.end, calendars: asked))
        return CalendarReading(
            calendars: calendars.map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "Other") },
            candidates: events.compactMap(CalendarCandidate.init)
        )
    }
}

private extension CalendarCandidate {
    init?(_ event: EKEvent) {
        guard let start = event.startDate, let end = event.endDate, let calendar = event.calendar else { return nil }
        let guests = event.attendees ?? []
        let isOrganizer = event.organizer?.isCurrentUser == true
        self.init(
            series: event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier,
            title: event.title ?? "",
            start: start,
            end: end,
            isAllDay: event.isAllDay,
            isCancelled: event.status == .canceled,
            calendar: calendar.calendarIdentifier,
            // Someone else organising it makes it an invitation, even when its guests are hidden.
            answer: Answer(
                isInvitation: !guests.isEmpty || (event.organizer != nil && !isOrganizer),
                isOrganizer: isOrganizer,
                reply: guests.first(where: \.isCurrentUser).map { Reply($0.participantStatus) }
            )
        )
    }
}

private extension CalendarCandidate.Reply {
    init(_ status: EKParticipantStatus) {
        self = switch status {
        case .accepted: .accepted
        case .pending, .tentative: .undecided
        case .declined: .declined
        default: .other
        }
    }
}
