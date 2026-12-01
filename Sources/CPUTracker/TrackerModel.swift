import AppKit
import Combine
import ProcessCore

/// Owns the scanner (on a background queue) and publishes results to the UI on the main thread.
final class TrackerModel: ObservableObject {
    @Published private(set) var groups: [ProjectGroup] = []
    @Published var expanded: Set<String> = []
    /// Project waiting for the second click on its Kill button.
    @Published private(set) var confirmingProject: String?
    /// Processes still alive 3 s after SIGTERM; they get a Force kill button.
    @Published private(set) var stubborn: Set<ProcessIdentity> = []

    var totalCPU: Double { groups.reduce(0) { $0 + $1.totalCPU } }

    /// While the panel is open, rows keep their order so buttons don't jump under the cursor.
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            if panelOpen { frozenOrder = nil; scanNow() }
            reschedule()
        }
    }

    let settings: AppSettings
    private let queue = DispatchQueue(label: "cpu-tracker.scanner", qos: .utility)
    private let scanner: ProcessScanner
    private var timer: DispatchSourceTimer?
    private var frozenOrder: [String]?
    private var cancellables: Set<AnyCancellable> = []

    init(settings: AppSettings) {
        self.settings = settings
        scanner = ProcessScanner(watchedFolders: settings.watchedFolders)

        settings.$watchedFolders.dropFirst().sink { [weak self] folders in
            guard let self else { return }
            self.queue.async { self.scanner.watchedFolders = folders }
            self.scanNow()
        }.store(in: &cancellables)
        settings.$openInterval.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.reschedule() }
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
        // With the panel closed only the menu bar label is visible: skip the update
        // (and the redraw) when the label would read the same.
        if !panelOpen, stubborn.isEmpty, Self.labelKey(result) == Self.labelKey(groups) { return }
        var ordered = result
        if panelOpen {
            if let order = frozenOrder {
                let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
                ordered.sort { (rank[$0.id] ?? Int.max, $0.name) < (rank[$1.id] ?? Int.max, $1.name) }
            }
            frozenOrder = ordered.map(\.id)
        }
        groups = ordered
        let alive = Set(result.flatMap { $0.processes.map(\.identity) })
        stubborn.formIntersection(alive)
        expanded.formIntersection(Set(result.map(\.id)))
    }

    static func labelKey(_ groups: [ProjectGroup]) -> String {
        "\(groups.count)|\(Format.labelPercent(groups.reduce(0) { $0 + $1.totalCPU }))"
    }

    // MARK: Actions

    func kill(_ process: NodeProcess) {
        terminate([process.identity])
    }

    /// First click arms the button for 3 s; the second click kills the whole project.
    func killProject(_ group: ProjectGroup) {
        guard confirmingProject == group.id else {
            confirmingProject = group.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                if self?.confirmingProject == group.id { self?.confirmingProject = nil }
            }
            return
        }
        confirmingProject = nil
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
