import Foundation

/// Finds node processes that run from the watched folders and samples their CPU/memory.
/// Not thread-safe: use one instance from one serial queue.
public final class ProcessScanner {
    public var watchedFolders: [String] {
        didSet { roots = watchedFolders.map(Paths.normalize); staticInfo.removeAll() }
    }
    /// Ports change rarely and cost more to read, so they refresh on their own interval
    /// (or right away when a new process shows up).
    public var portInterval: TimeInterval = 10

    private var roots: [String]

    private struct DevInfo {
        let arguments: [String]
        let command: String
        let cwd: String
        let projectPath: String
        let launcher: Launcher?
    }

    private struct StaticInfo {
        let startTime: UInt64
        /// nil = a node process outside the watched folders (cached so we don't re-read it).
        let dev: DevInfo?
    }

    private var staticInfo: [pid_t: StaticInfo] = [:]
    private var lastCPUNanos: [ProcessIdentity: UInt64] = [:]
    private var lastSampleAt: UInt64?
    private var ports: [ProcessIdentity: [UInt16]] = [:]
    private var lastPortScanAt: Date = .distantPast

    /// Samples kept per process and per project for the sparklines (memory only).
    public static let historyLength = 60
    private var processHistory: [ProcessIdentity: [Double]] = [:]
    private var projectHistory: [String: [Double]] = [:]

    public init(watchedFolders: [String]) {
        self.watchedFolders = watchedFolders
        self.roots = watchedFolders.map(Paths.normalize)
    }

    public func scan() -> [ProjectGroup] {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let wallDelta = lastSampleAt.map { now > $0 ? now - $0 : 0 } ?? 0
        lastSampleAt = now

        var found: [(info: proc_taskallinfo, identity: ProcessIdentity, dev: DevInfo)] = []
        var alivePIDs = Set<pid_t>()
        var ppidOf: [pid_t: pid_t] = [:]

        for pid in LibProc.userPIDs() where pid > 0 {
            let cached = staticInfo[pid]
            if cached == nil, LibProc.name(pid) != "node" { continue }
            guard let info = LibProc.taskAllInfo(pid) else { continue }
            let start = UInt64(info.pbsd.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbsd.pbi_start_tvusec)

            var entry = cached
            if entry == nil || entry!.startTime != start {
                if cached != nil, LibProc.name(pid) != "node" { staticInfo[pid] = nil; continue }
                entry = StaticInfo(startTime: start, dev: classify(pid, ppid: pid_t(info.pbsd.pbi_ppid)))
                staticInfo[pid] = entry
            }
            alivePIDs.insert(pid)
            ppidOf[pid] = pid_t(info.pbsd.pbi_ppid)
            if let dev = entry!.dev {
                found.append((info, ProcessIdentity(pid: pid, startTime: start), dev))
            }
        }
        staticInfo = staticInfo.filter { alivePIDs.contains($0.key) }

        let identities = Set(found.map(\.identity))
        let devPIDs = Set(found.map(\.identity.pid))
        let needPorts = Date().timeIntervalSince(lastPortScanAt) >= portInterval
            || !identities.isSubset(of: Set(ports.keys))
        if needPorts {
            ports = Dictionary(uniqueKeysWithValues: found.map { ($0.identity, LibProc.listeningTCPPorts($0.identity.pid)) })
            lastPortScanAt = Date()
        } else {
            ports = ports.filter { identities.contains($0.key) }
        }

        var cpuNow: [ProcessIdentity: UInt64] = [:]
        let processes: [NodeProcess] = found.map { item in
            let cpu = LibProc.machToNanos(item.info.ptinfo.pti_total_user &+ item.info.ptinfo.pti_total_system)
            cpuNow[item.identity] = cpu
            var percent = 0.0
            if wallDelta > 0, let prev = lastCPUNanos[item.identity], cpu >= prev {
                percent = Double(cpu - prev) / Double(wallDelta) * 100
                Self.append(percent, to: &processHistory[item.identity, default: []])
            }
            return NodeProcess(
                identity: item.identity,
                ppid: devParent(of: item.identity.pid, devPIDs: devPIDs, ppidOf: ppidOf),
                arguments: item.dev.arguments,
                command: item.dev.command,
                cwd: item.dev.cwd,
                projectPath: item.dev.projectPath,
                launcher: item.dev.launcher,
                isOrphan: ppidOf[item.identity.pid] == 1,
                cpuPercent: percent,
                memoryBytes: item.info.ptinfo.pti_resident_size,
                ports: ports[item.identity] ?? []
            )
        }
        lastCPUNanos = cpuNow
        processHistory = processHistory.filter { cpuNow[$0.key] != nil }

        var groups = Grouping.groups(processes)
        var seenProjects = Set<String>()
        for i in groups.indices {
            let path = groups[i].path
            seenProjects.insert(path)
            if wallDelta > 0 { Self.append(groups[i].totalCPU, to: &projectHistory[path, default: []]) }
            groups[i].cpuHistory = projectHistory[path] ?? []
        }
        projectHistory = projectHistory.filter { seenProjects.contains($0.key) }
        return groups.map { group in
            ProjectGroup(path: group.path, processes: group.processes.map { p in
                var copy = p
                copy.cpuHistory = processHistory[p.identity] ?? []
                return copy
            }, cpuHistory: group.cpuHistory)
        }
    }

    static func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }

    /// The nearest dev-node ancestor, looking through non-node intermediates such as
    /// `npm run dev` → `sh -c vite` → `node vite`. Returns the real ppid if none is found.
    private func devParent(of pid: pid_t, devPIDs: Set<pid_t>, ppidOf: [pid_t: pid_t]) -> pid_t {
        let direct = ppidOf[pid] ?? 0
        var current = direct
        for _ in 0..<4 where current > 1 {
            if devPIDs.contains(current) { return current }
            if let next = ppidOf[current] {
                current = next
            } else if let info = LibProc.taskAllInfo(current) {
                current = pid_t(info.pbsd.pbi_ppid)
            } else {
                break
            }
        }
        return direct
    }

    private func classify(_ pid: pid_t, ppid: pid_t) -> DevInfo? {
        let cwd = LibProc.cwd(pid) ?? ""
        let args = LibProc.arguments(pid) ?? []

        // Prefer the project whose code runs (e.g. an MCP server started from another folder),
        // then the folder it was started from.
        if let script = Self.scriptPath(args, cwd: cwd),
           let root = roots.first(where: { Paths.isUnder(script, $0) }) {
            let dir = (script as NSString).deletingLastPathComponent
            let project = Paths.projectRoot(from: dir, within: root)
            return DevInfo(arguments: args, command: CommandFormatter.display(arguments: args, projectPath: project),
                           cwd: cwd, projectPath: project, launcher: launcher(ppid))
        }
        if let root = roots.first(where: { Paths.isUnder(cwd, $0) }) {
            let project = Paths.projectRoot(from: cwd, within: root)
            return DevInfo(arguments: args, command: CommandFormatter.display(arguments: args, projectPath: project),
                           cwd: cwd, projectPath: project, launcher: launcher(ppid))
        }
        return nil
    }

    /// Who started the process, e.g. the Claude session (and its project) that runs an MCP server.
    private func launcher(_ ppid: pid_t) -> Launcher? {
        LauncherResolver.resolve(startingAt: ppid) { pid in
            guard let info = LibProc.taskAllInfo(pid) else { return nil }
            return LauncherResolver.Info(name: LibProc.name(pid) ?? "?", ppid: pid_t(info.pbsd.pbi_ppid),
                                         cwd: LibProc.cwd(pid), path: LibProc.path(pid))
        }
    }

    static func scriptPath(_ args: [String], cwd: String) -> String? {
        guard let script = args.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return nil }
        if script.hasPrefix("/") { return script }
        guard !cwd.isEmpty, script.contains("/") || script.hasSuffix(".js") || script.hasSuffix(".mjs") || script.hasSuffix(".ts") else { return nil }
        return (cwd as NSString).appendingPathComponent(script)
    }
}
