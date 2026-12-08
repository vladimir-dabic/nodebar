import AppKit
import Combine
import ProcessCore

enum ViewMode: String, CaseIterable, Identifiable {
    case projects, sessions, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .projects: return "Projects"
        case .sessions: return "Sessions"
        case .all: return "All"
        }
    }
}

enum SortKey: String {
    case cpu, memory, age
}

/// Owns the scanner (on a background queue) and publishes results to the UI on the main thread.
final class TrackerModel: ObservableObject {
    @Published private(set) var projects: [ProjectGroup] = []
    @Published private(set) var sessions: [SessionGroup] = []
    @Published private(set) var allProcesses: [NodeProcess] = []

    @Published var viewMode: ViewMode {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode"); rebuild() }
    }
    /// Sort of the "All" list. Clicking the same column again does nothing; one direction per key.
    @Published var sortKey: SortKey = .cpu {
        didSet { frozen["all"] = nil; rebuild() }
    }

    @Published var expanded: Set<String> = []
    /// Group waiting for the second click on its Kill button.
    @Published private(set) var confirmingGroup: String?
    /// Processes still alive 3 s after SIGTERM; they get a Force kill button.
    @Published private(set) var stubborn: Set<ProcessIdentity> = []
    /// Processes that have stayed over the CPU alert limit for the alert duration.
    @Published private(set) var busy: Set<ProcessIdentity> = []

    var processCount: Int { lastResult.reduce(0) { $0 + $1.processes.count } }
    var orphanCount: Int { lastResult.reduce(0) { $0 + $1.processes.filter(\.isOrphan).count } }
    var totalCPU: Double { lastResult.reduce(0) { $0 + $1.totalCPU } }

    /// While the panel is open, rows keep their order so buttons don't jump under the cursor.
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            if panelOpen { frozen.removeAll(); scanNow() }
            reschedule()
        }
    }

    let settings: AppSettings
    private let queue = DispatchQueue(label: "nodebar.scanner", qos: .utility)
    private let scanner: ProcessScanner
    private var timer: DispatchSourceTimer?
    @Published private var lastResult: [ProjectGroup] = []
    /// Order of row ids per view, kept while the panel is open.
    private var frozen: [String: [String]] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var alerts: CPUAlertTracker
    private let notifier = AlertNotifier()

    init(settings: AppSettings) {
        self.settings = settings
        viewMode = UserDefaults.standard.string(forKey: "viewMode").flatMap(ViewMode.init) ?? .projects
        scanner = ProcessScanner(watchedFolders: settings.watchedFolders)
        alerts = CPUAlertTracker(threshold: settings.alertThreshold, duration: settings.alertDuration)
        notifier.setUp()
        notifier.onKill = { [weak self] identity in self?.terminate([identity]) }

        settings.$watchedFolders.dropFirst().sink { [weak self] folders in
            guard let self else { return }
            self.queue.async { self.scanner.watchedFolders = folders }
            self.scanNow()
        }.store(in: &cancellables)
        settings.$openInterval.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.reschedule() }
        }.store(in: &cancellables)

        settings.$alertThreshold.dropFirst().sink { [weak self] value in
            self?.alerts.threshold = value; self?.alerts.reset()
        }.store(in: &cancellables)
        settings.$alertDuration.dropFirst().sink { [weak self] value in
            self?.alerts.duration = value; self?.alerts.reset()
        }.store(in: &cancellables)
        settings.$alertsEnabled.dropFirst().sink { [weak self] _ in
            self?.alerts.reset(); self?.busy = []
        }.store(in: &cancellables)

        reschedule()
        scanNow()
    }

    // MARK: Sampling

    private func reschedule() {
        timer?.cancel()
        let interval = panelOpen ? settings.openInterval : settings.closedInterval
        let t = DispatchSource.makeTimerSource(queue: queue)
        // Generous leeway lets macOS coalesce wake-ups (cheaper on energy).
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(interval * 200)))
        t.setEventHandler { [weak self] in self?.runScan() }
        t.resume()
        timer = t
    }

    func scanNow() { queue.async { [weak self] in self?.runScan() } }

    private func runScan() {
        let result = scanner.scan()
        DispatchQueue.main.async { [weak self] in self?.publish(result) }
    }

    private func publish(_ result: [ProjectGroup]) {
        checkAlerts(result.flatMap(\.processes))
        // With the panel closed only the menu bar label is visible: skip the update
        // (and the redraw) when the label would read the same.
        if !panelOpen, stubborn.isEmpty, Self.labelKey(result) == Self.labelKey(lastResult) { return }
        lastResult = result
        let alive = Set(result.flatMap { $0.processes.map(\.identity) })
        stubborn.formIntersection(alive)
        rebuild()
    }

    private func checkAlerts(_ processes: [NodeProcess]) {
        guard settings.alertsEnabled else { return }
        for process in alerts.update(processes) {
            notifier.notify(process, threshold: alerts.threshold, duration: alerts.duration)
        }
        if busy != alerts.sustained { busy = alerts.sustained }
    }

    /// Builds the list for the current view from the last scan.
    private func rebuild() {
        switch viewMode {
        case .projects:
            projects = stable(lastResult, view: "projects", id: \.id)
        case .sessions:
            sessions = stable(Grouping.sessions(lastResult.flatMap(\.processes)), view: "sessions", id: \.id)
        case .all:
            allProcesses = stable(sorted(lastResult.flatMap(\.processes)), view: "all", id: Self.rowID)
        }
    }

    private func sorted(_ processes: [NodeProcess]) -> [NodeProcess] {
        switch sortKey {
        case .cpu: return processes.sorted { ($0.cpuPercent, $1.pid) > ($1.cpuPercent, $0.pid) }
        case .memory: return processes.sorted { ($0.memoryBytes, $1.pid) > ($1.memoryBytes, $0.pid) }
        case .age: return processes.sorted { $0.identity.startTime < $1.identity.startTime }
        }
    }

    static func rowID(_ p: NodeProcess) -> String { "\(p.pid)-\(p.identity.startTime)" }

    /// While the panel is open, keep the order rows had when it opened; new rows go last.
    private func stable<T>(_ items: [T], view: String, id: (T) -> String) -> [T] {
        guard panelOpen else { return items }
        var result = items
        if let order = frozen[view] {
            let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let original = Dictionary(items.enumerated().map { (id($1), $0) }, uniquingKeysWith: { a, _ in a })
            result.sort { (rank[id($0)] ?? Int.max, original[id($0)] ?? 0) < (rank[id($1)] ?? Int.max, original[id($1)] ?? 0) }
        }
        frozen[view] = result.map(id)
        return result
    }

    static func labelKey(_ groups: [ProjectGroup]) -> String {
        let processes = groups.flatMap(\.processes)
        let cpu = processes.reduce(0) { $0 + $1.cpuPercent }
        return "\(processes.count)|\(processes.filter(\.isOrphan).count)|\(Format.labelPercent(cpu))"
    }

    // MARK: Actions

    func kill(_ process: NodeProcess) {
        terminate([process.identity])
    }

    /// First click arms the button for 3 s; the second click kills the whole group.
    func killGroup<G: ProcessGroupProtocol>(_ group: G) {
        guard confirmingGroup == group.id else {
            confirmingGroup = group.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                if self?.confirmingGroup == group.id { self?.confirmingGroup = nil }
            }
            return
        }
        confirmingGroup = nil
        terminate(group.killOrder)
    }

    func forceKill(_ identities: [ProcessIdentity]) {
        queue.async { [weak self] in
            ProcessKiller.forceKill(identities)
            DispatchQueue.main.async { self?.stubborn.subtract(identities) }
            self?.runScanSoon()
        }
    }

    private func terminate(_ identities: [ProcessIdentity]) {
        queue.async { [weak self] in
            ProcessKiller.terminate(identities)
            self?.runScanSoon()
            self?.queue.asyncAfter(deadline: .now() + 3) {
                let survivors = identities.filter(ProcessKiller.isAlive)
                DispatchQueue.main.async { self?.stubborn.formUnion(survivors) }
            }
        }
    }

    private func runScanSoon() {
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.runScan() }
    }

    // MARK: Helpers for the UI

    func openInBrowser(port: UInt16) {
        if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}
