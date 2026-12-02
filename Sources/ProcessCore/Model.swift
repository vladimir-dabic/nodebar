import Foundation

/// Identifies one process instance (a PID can be reused after a process exits).
public struct ProcessIdentity: Hashable {
    public let pid: pid_t
    public let startTime: UInt64   // microseconds since epoch

    public init(pid: pid_t, startTime: UInt64) {
        self.pid = pid
        self.startTime = startTime
    }
}

public struct NodeProcess: Identifiable, Hashable {
    public let identity: ProcessIdentity
    public let ppid: pid_t
    public let arguments: [String]
    public let command: String
    public let cwd: String
    public let projectPath: String
    /// The app/session that started it (looking past shells and npm), if known.
    public var launcher: Launcher? = nil
    /// The launcher is gone and the process was reparented to launchd: probably left behind.
    public var isOrphan: Bool = false
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var ports: [UInt16]
    /// Depth inside its project's process tree (0 = top-level).
    public var depth: Int = 0
    /// Recent CPU % samples, oldest first (at most `ProcessScanner.historyLength`).
    public var cpuHistory: [Double] = []

    public var pid: pid_t { identity.pid }
    public var startDate: Date { Date(timeIntervalSince1970: Double(identity.startTime) / 1_000_000) }
    public var id: ProcessIdentity { identity }
}

/// Anything the panel shows as an expandable group of processes (a project or a session).
public protocol ProcessGroupProtocol: Identifiable where ID == String {
    var name: String { get }
    /// Folder to open in Finder: the project folder, or the session's working folder.
    var folder: String? { get }
    var processes: [NodeProcess] { get }
    var cpuHistory: [Double] { get }
}

public extension ProcessGroupProtocol {
    var totalCPU: Double { processes.reduce(0) { $0 + $1.cpuPercent } }
    var totalMemory: UInt64 { processes.reduce(0) { $0 + $1.memoryBytes } }
    var ports: [UInt16] { Array(Set(processes.flatMap(\.ports))).sorted() }

    /// Children first, then parents, so a parent can't respawn a child we just killed.
    var killOrder: [ProcessIdentity] {
        processes.sorted { $0.depth > $1.depth }.map(\.identity)
    }
}

public struct ProjectGroup: ProcessGroupProtocol, Hashable {
    public let path: String
    public let processes: [NodeProcess]   // tree order: parent before its children
    /// Recent total CPU % samples of the project, oldest first.
    public var cpuHistory: [Double] = []

    public var id: String { path }
    public var name: String { Paths.displayName(forProject: path) }
    public var folder: String? { path }
}

/// Processes grouped by who started them (e.g. one Claude session), across projects.
public struct SessionGroup: ProcessGroupProtocol, Hashable {
    public let launcher: Launcher?
    public let processes: [NodeProcess]
    public let cpuHistory: [Double]

    public var id: String { "session:" + (launcher.map { $0.app + "|" + ($0.folder ?? "") } ?? "unknown") }
    public var name: String { launcher?.label ?? "Unknown launcher" }
    public var folder: String? { launcher?.folder }
}

public enum Paths {
    public static func isUnder(_ path: String, _ root: String) -> Bool {
        if path == root { return true }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix)
    }

    /// Expands "~" and resolves symlinks so it matches kernel-reported paths.
    public static func normalize(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
    }

    /// Generic folder names get their parent for context: ".../modeler/mcp" → "modeler/mcp".
    static let genericNames: Set<String> = [
        "mcp", "server", "app", "web", "api", "client", "frontend", "backend", "src", "site", "ui", "cli",
    ]

    public static func displayName(forProject path: String) -> String {
        let name = (path as NSString).lastPathComponent
        guard genericNames.contains(name.lowercased()) else { return name }
        let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return parent.isEmpty || parent == "/" ? name : "\(parent)/\(name)"
    }

    public static func abbreviateHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        return isUnder(path, home) ? "~" + path.dropFirst(home.count) : path
    }

    /// Nearest folder with a package.json, walking up from `start` but not above `root`.
    /// Anything inside node_modules belongs to the project that contains node_modules.
    public static func projectRoot(from start: String, within root: String,
                                   fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
        var dir = start
        if let r = dir.range(of: "/node_modules/") {
            dir = String(dir[..<r.lowerBound])
        } else if dir.hasSuffix("/node_modules") {
            dir = String(dir.dropLast("/node_modules".count))
        }
        var current = dir
        while isUnder(current, root) {
            if fileExists(current + "/package.json") { return current }
            if current == root || current == "/" { break }
            current = (current as NSString).deletingLastPathComponent
        }
        return dir
    }
}

public struct Launcher: Hashable {
    public let app: String        // "Claude", "VS Code", "Terminal", "zsh"…
    public let folder: String?    // working folder of the launching session

    public init(app: String, folder: String?) {
        self.app = app
        self.folder = folder
    }

    public var label: String {
        guard let folder else { return app }
        return "\(app) · \((folder as NSString).lastPathComponent)"
    }
}

public enum LauncherResolver {
    public struct Info {
        public let name: String
        public let ppid: pid_t
        public let cwd: String?
        public let path: String?

        public init(name: String, ppid: pid_t, cwd: String?, path: String? = nil) {
            self.name = name
            self.ppid = ppid
            self.cwd = cwd
            self.path = path
        }
    }

    /// Processes that only pass a command along; the launcher is whatever started them.
    static let wrappers: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "env", "login", "caffeinate",
        "node", "npm", "npx", "pnpm", "yarn", "bun", "tsx", "nodemon",
    ]

    /// Walks up from the parent, past shells and package managers, to the app or session
    /// that started the process. Its folder is the launcher's cwd, or the nearest shell's
    /// cwd when the launcher sits in / or ~ (e.g. Terminal).
    public static func resolve(startingAt parent: pid_t, lookup: (pid_t) -> Info?) -> Launcher? {
        var pid = parent
        var nearestCwd: String?
        var first: Info?
        for _ in 0..<8 {
            guard pid > 1, let info = lookup(pid) else { break }
            if first == nil { first = info }
            if wrappers.contains(info.name.lowercased()) {
                if nearestCwd == nil, let cwd = info.cwd, isUseful(cwd) { nearestCwd = cwd }
                pid = info.ppid
                continue
            }
            let own = info.cwd.flatMap { isUseful($0) ? $0 : nil }
            return Launcher(app: displayName(info), folder: own ?? nearestCwd)
        }
        guard let first else { return nil }
        return Launcher(app: displayName(first), folder: nearestCwd)
    }

    static func isUseful(_ cwd: String) -> Bool { cwd != "/" && cwd != NSHomeDirectory() }

    static func displayName(_ info: Info) -> String {
        let name = info.name
        // Claude Code runs from ~/.local/share/claude/versions/<version>, so its name is a version.
        if name.lowercased() == "claude" || (info.path?.contains("/claude/") ?? false) { return "Claude" }
        if name.hasPrefix("Code Helper") || name == "Electron" || name == "Code" { return "VS Code" }
        if name.hasPrefix("Cursor") { return "Cursor" }
        return name
    }
}

public enum CommandFormatter {
    private static let cliNames: [String: String] = [
        "npm-cli.js": "npm", "npx-cli.js": "npx", "pnpm.cjs": "pnpm", "pnpm.js": "pnpm", "yarn.js": "yarn",
    ]

    /// Human-friendly command: drops the node binary, shortens node_modules and project paths.
    public static func display(arguments: [String], projectPath: String) -> String {
        guard let first = arguments.first else { return "node" }
        let looksLikeNode = first == "node" || first.hasSuffix("/node")
        // A process that rewrote its title (e.g. "npm run dev") arrives as one string.
        guard looksLikeNode else { return arguments.joined(separator: " ") }
        let rest = arguments.dropFirst().map { shorten($0, projectPath: projectPath) }
        return rest.isEmpty ? "node" : rest.joined(separator: " ")
    }

    static func shorten(_ arg: String, projectPath: String) -> String {
        guard arg.hasPrefix("/") else { return arg }
        let base = (arg as NSString).lastPathComponent
        if let cli = cliNames[base] { return cli }
        if arg.contains("/node_modules/.bin/") { return base }
        if let r = arg.range(of: "/node_modules/", options: .backwards) {
            let parts = arg[r.upperBound...].split(separator: "/")
            guard let head = parts.first else { return base }
            if head.hasPrefix("@"), parts.count > 1 { return "\(head)/\(parts[1])" }
            return String(head)
        }
        if Paths.isUnder(arg, projectPath), arg != projectPath {
            return String(arg.dropFirst(projectPath.count + 1))
        }
        return Paths.abbreviateHome(arg)
    }
}

public enum Grouping {
    /// Groups processes by project and orders each group as a tree (parent, then its children).
    public static func groups(_ processes: [NodeProcess]) -> [ProjectGroup] {
        let byProject = Dictionary(grouping: processes, by: \.projectPath)
        return byProject.map { path, procs in
            ProjectGroup(path: path, processes: treeOrder(procs), cpuHistory: [])
        }
        .sorted { a, b in
            let ca = (a.totalCPU * 10).rounded(), cb = (b.totalCPU * 10).rounded()
            return ca != cb ? ca > cb : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Groups processes by launcher (app + folder). Histories are summed, aligned on the newest sample.
    public static func sessions(_ processes: [NodeProcess]) -> [SessionGroup] {
        Dictionary(grouping: processes) { $0.launcher }
            .map { launcher, procs in
                SessionGroup(launcher: launcher, processes: treeOrder(procs),
                             cpuHistory: sumHistories(procs.map(\.cpuHistory)))
            }
            .sorted { a, b in
                let ca = (a.totalCPU * 10).rounded(), cb = (b.totalCPU * 10).rounded()
                return ca != cb ? ca > cb : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    static func sumHistories(_ histories: [[Double]]) -> [Double] {
        let length = histories.map(\.count).max() ?? 0
        var total = [Double](repeating: 0, count: length)
        for h in histories {
            let offset = length - h.count
            for (i, v) in h.enumerated() { total[offset + i] += v }
        }
        return total
    }

    static func treeOrder(_ procs: [NodeProcess]) -> [NodeProcess] {
        let pids = Set(procs.map(\.pid))
        let children = Dictionary(grouping: procs.filter { pids.contains($0.ppid) && $0.ppid != $0.pid }, by: \.ppid)
        let roots = procs.filter { !pids.contains($0.ppid) || $0.ppid == $0.pid }.sorted { $0.pid < $1.pid }
        var result: [NodeProcess] = []
        var seen = Set<pid_t>()
        func visit(_ p: NodeProcess, _ depth: Int) {
            guard seen.insert(p.pid).inserted else { return }
            var copy = p
            copy.depth = depth
            result.append(copy)
            for c in (children[p.pid] ?? []).sorted(by: { $0.pid < $1.pid }) { visit(c, depth + 1) }
        }
        roots.forEach { visit($0, 0) }
        // Cycles can't happen with real ppids, but never drop a process.
        for p in procs where !seen.contains(p.pid) { visit(p, 0) }
        return result
    }
}
