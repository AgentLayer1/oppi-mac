import AppKit
import Observation

enum CalendarAccess: Sendable {
    case allowed, notAsked, refused
}

struct CalendarReading: Sendable {
    let calendars: [CalendarChoice]
    let candidates: [CalendarCandidate]
}

/// Where events come from: the Mac's calendar, or made-up ones in a test or a picture.
struct CalendarSource: Sendable {
    let access: @Sendable () -> CalendarAccess
    let ask: @Sendable () async throws -> Void
    let read: @Sendable (DateInterval, Set<CalendarChoice.ID>) async throws -> CalendarReading

    static var mac: CalendarSource {
        let reader = CalendarReader()
        return CalendarSource(access: { CalendarReader.access }, ask: { try await reader.askPermission() }, read: { try await reader.read($0, of: $1) })
    }
}

/// Keeps one file in each agent's home with the calendars the operator ticked for it, and takes it away when none are.
@MainActor
@Observable
final class Calendars {
    private(set) var access: CalendarAccess
    /// Every calendar on the Mac, empty until one is needed.
    private(set) var all: [CalendarChoice] = []
    /// How many events each agent isn't told about, because they don't say whether the operator is a guest.
    private(set) var unclear: [AgentHome.ID: Int] = [:]
    private(set) var problem: String?

    @ObservationIgnored private let agents: Agents
    @ObservationIgnored private let source: CalendarSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isReading = false
    /// Something changed since the last read began, so another follows it.
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var waiting: Task<Void, any Error>?
    @ObservationIgnored private var resting: Task<Void, any Error>?

    private static let foldersKey = "calendarFolders"

    init(agents: Agents, source: CalendarSource = .mac, defaults: UserDefaults = .standard) {
        self.agents = agents
        self.source = source
        self.defaults = defaults
        access = source.access()
    }

    /// The agents that may see something now.
    private var wanted: [AgentHome] {
        guard source.access() == .allowed else { return [] }
        return agents.configuration.homes.filter { $0.calendars?.isEmpty == false }
    }

    /// Where this copy of the app wrote a file, kept so a removed agent's still goes. Only these are ever deleted: a debug
    /// build must leave the files of the Oppi in use alone.
    private var folders: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.foldersKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.foldersKey) }
    }

    /// Watches for whatever can change a file, for as long as the app runs. With nothing ticked nothing is read, and no
    /// timer runs.
    func start() {
        watchSettings()
        // An account that syncs changes many events at once, which is one refresh.
        watch(CalendarReader.changed, after: .seconds(2))
        watch(.NSCalendarDayChanged)
        watch(.NSSystemTimeZoneDidChange)
        watch(NSWorkspace.didWakeNotification, from: NSWorkspace.shared.notificationCenter)
        refresh(after: .zero)
    }

    private func watch(_ name: Notification.Name, from center: NotificationCenter = .default, after wait: Duration = .zero) {
        Task { [weak self] in
            for await _ in center.notifications(named: name).map({ _ in }) {
                self?.refresh(after: wait)
            }
        }
    }

    private func watchSettings() {
        withObservationTracking { _ = agents.configuration } onChange: { [weak self] in
            Task { @MainActor in
                self?.watchSettings()
                self?.refresh(after: .zero)
            }
        }
    }

    /// A new change restarts the wait, so a burst of them is read once.
    private func refresh(after wait: Duration) {
        waiting?.cancel()
        waiting = Task {
            try await Task.sleep(for: wait)
            // Not part of the wait, so a change that comes in doesn't stop a read half way.
            Task {
                await refresh()
                rest()
            }
        }
    }

    /// Looks again in half an hour, in case macOS never said something changed.
    private func rest() {
        resting?.cancel()
        resting = wanted.isEmpty ? nil : Task {
            try await Task.sleep(for: .seconds(30 * 60), tolerance: .seconds(5 * 60))
            refresh(after: .zero)
        }
    }

    func ask() async {
        do {
            try await source.ask()
            problem = nil
        } catch {
            problem = "macOS couldn't ask: \(error.localizedDescription)"
        }
        await list()
    }

    /// Finds the calendars to choose from, for Settings.
    func list() async {
        access = source.access()
        guard access == .allowed else { return }
        do {
            all = try await source.read(CalendarFile.window(at: .now, in: .autoupdatingCurrent), []).calendars
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Brings every file up to date. One read at a time: a change during it throws its result away and reads again, so a
    /// calendar just unticked can't come back.
    func refresh() async {
        access = source.access()
        problem = nil
        tidy()
        isDue = true
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        while isDue {
            isDue = false
            let asked = wanted
            if asked.isEmpty { return }
            let now = Date.now
            let timeZone = TimeZone.autoupdatingCurrent
            do {
                let ids = Set(asked.flatMap { $0.calendars ?? [] }.map(\.id))
                let reading = try await source.read(CalendarFile.window(at: now, in: timeZone), ids)
                if choices(wanted) == choices(asked) {
                    all = reading.calendars
                    asked.forEach { update($0, from: reading, at: now, in: timeZone) }
                } else {
                    tidy()
                    isDue = true
                }
            } catch {
                // The old file stays, and says how old it is.
                problem = error.localizedDescription
            }
        }
    }

    private func choices(_ homes: [AgentHome]) -> [URL: [CalendarChoice]] {
        Dictionary(homes.map { ($0.folder, $0.calendars ?? []) }) { first, _ in first }
    }

    private func update(_ home: AgentHome, from reading: CalendarReading, at now: Date, in timeZone: TimeZone) {
        let ticked = Set((home.calendars ?? []).map(\.id))
        let names = Dictionary(reading.calendars.filter { ticked.contains($0.id) }.map { ($0.id, $0.title) }) { first, _ in first }
        // With every ticked calendar gone, a file with no events would say the days are free.
        guard !names.isEmpty else { return remove(from: home) }
        let file = CalendarFile(reading.candidates, names: names, at: now, in: timeZone)
        unclear[home.id] = file.unclear
        attempt {
            folders.insert(home.folder.path)
            try file.write(to: home)
        }
    }

    /// Takes the file from every home that shouldn't have one now.
    private func tidy() {
        let kept = Set(wanted.map(\.folder.path))
        unclear = unclear.filter { id, _ in wanted.contains { $0.id == id } }
        for path in folders.subtracting(kept) {
            remove(from: AgentHome(id: UUID(), folder: URL(filePath: path)))
        }
    }

    private func remove(from home: AgentHome) {
        unclear[home.id] = nil
        attempt {
            guard folders.contains(home.folder.path) else { return }
            try CalendarFile.remove(from: home)
            folders.remove(home.folder.path)
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}
