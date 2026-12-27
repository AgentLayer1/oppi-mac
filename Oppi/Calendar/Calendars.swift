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
    /// Settings wants the list, whether or not anything is ticked.
    @ObservationIgnored private var isListing = false
    @ObservationIgnored private var waiting: Task<Void, any Error>?
    @ObservationIgnored private var resting: Task<Void, any Error>?

    private static let writtenKey = "calendarFiles"

    init(agents: Agents, source: CalendarSource = .mac, defaults: UserDefaults = .standard) {
        self.agents = agents
        self.source = source
        self.defaults = defaults
        access = source.access()
    }

    /// The agents that may see something now.
    private var wanted: [AgentHome] {
        guard source.access() == .allowed else { return [] }
        return agents.configuration.homes.filter { !$0.ticked.isEmpty }
    }

    /// The homes this copy of the app wrote a file in, each with every calendar the file there may hold, kept so that one
    /// from a calendar no longer ticked goes, a removed agent's included. Only these are ever deleted: a debug build must
    /// leave the files of the Oppi in use alone.
    private var written: [String: [CalendarChoice.ID]] {
        get { defaults.dictionary(forKey: Self.writtenKey) as? [String: [CalendarChoice.ID]] ?? [:] }
        set { defaults.set(newValue, forKey: Self.writtenKey) }
    }

    /// Watches for whatever can change a file, for as long as the app runs. With nothing ticked nothing is read, and once
    /// no file is left no timer runs.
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
            Task { await refresh() }
        }
    }

    /// Looks again in half an hour, in case macOS never said something changed or a file couldn't be taken away.
    private func rest() {
        resting?.cancel()
        resting = wanted.isEmpty && written.isEmpty ? nil : Task {
            try await Task.sleep(for: .seconds(30 * 60), tolerance: .seconds(5 * 60))
            refresh(after: .zero)
        }
    }

    func ask() async {
        do {
            try await source.ask()
            await list()
        } catch {
            problem = "macOS couldn't ask: \(error.localizedDescription)"
        }
    }

    /// Finds the calendars to choose from, for Settings, where access may also just have changed.
    func list() async {
        isListing = true
        await refresh()
    }

    /// Brings every file up to date. One read at a time: a change during it throws its result away and reads again, so a
    /// calendar just unticked can't come back.
    func refresh() async {
        problem = nil
        tidy()
        isDue = true
        guard !isReading else { return }
        isReading = true
        while isDue {
            isDue = false
            await read()
        }
        isReading = false
        rest()
    }

    private func read() async {
        let asked = wanted
        guard access == .allowed, !asked.isEmpty || isListing else { return }
        isListing = false
        let now = Date.now
        let timeZone = TimeZone.autoupdatingCurrent
        let ids = Set(asked.flatMap(\.ticked))
        do {
            let reading = try await source.read(CalendarFile.window(at: now, in: timeZone), ids)
            all = reading.calendars
            if choices(wanted) == choices(asked) {
                if all.isEmpty { problem = problem ?? "macOS listed no calendars." }
                asked.forEach { update($0, from: reading, at: now, in: timeZone) }
            } else {
                tidy()
                isDue = true
            }
        } catch {
            // The old file stays, and says how old it is, unless what failed is the permission.
            tidy()
            // A file that couldn't be taken away matters more.
            if access == .allowed { problem = problem ?? error.localizedDescription }
        }
    }

    private func choices(_ homes: [AgentHome]) -> [URL: [CalendarChoice]] {
        Dictionary(homes.map { ($0.folder, $0.calendars ?? []) }) { first, _ in first }
    }

    private func update(_ home: AgentHome, from reading: CalendarReading, at now: Date, in timeZone: TimeZone) {
        let ticked = home.ticked
        let names = Dictionary(reading.calendars.filter { ticked.contains($0.id) }.map { ($0.id, $0.title) }) { first, _ in first }
        // With one of them missing, a file from the rest would say its days are free. Settings says which it is.
        guard names.count == ticked.count else { return remove(from: home) }
        let file = CalendarFile(reading.candidates, names: names, at: now, in: timeZone)
        unclear[home.id] = file.unclear
        attempt {
            // Until the new file is in place, the old one's calendars still count.
            written[home.folder.path] = ticked.union(written[home.folder.path] ?? []).sorted()
            try file.write(to: home)
            written[home.folder.path] = ticked.sorted()
        }
    }

    /// Takes away every file with something in it that its agent may not see now. The next read writes what is left.
    private func tidy() {
        access = source.access()
        let homes = wanted
        let ticked = Dictionary(homes.map { ($0.folder.path, $0.ticked) }) { first, _ in first }
        unclear = unclear.filter { id, _ in homes.contains { $0.id == id } }
        for (path, calendars) in written where !Set(calendars).isSubset(of: ticked[path] ?? []) {
            remove(from: AgentHome(id: UUID(), folder: URL(filePath: path)))
        }
    }

    private func remove(from home: AgentHome) {
        unclear[home.id] = nil
        attempt {
            // A folder that isn't there can come back, on a disk or from a backup, so its file is still owed.
            let folder = home.calendarFile.deletingLastPathComponent().path
            guard written[home.folder.path] != nil, FileManager.default.fileExists(atPath: folder) else { return }
            try CalendarFile.remove(from: home)
            written[home.folder.path] = nil
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}

private extension AgentHome {
    var ticked: Set<CalendarChoice.ID> { Set((calendars ?? []).map(\.id)) }
}
