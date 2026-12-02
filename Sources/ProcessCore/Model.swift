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
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var ports: [UInt16]
    /// Depth inside its project's process tree (0 = top-level).
    public var depth: Int = 0
    /// Recent CPU % samples, oldest first (at most `ProcessScanner.historyLength`).
    public var cpuHistory: [Double] = []

    public var pid: pid_t { identity.pid }
    public var id: ProcessIdentity { identity }
}

public struct ProjectGroup: Identifiable, Hashable {
    public let path: String
    public let processes: [NodeProcess]   // tree order: parent before its children
    /// Recent total CPU % samples of the project, oldest first.
    public var cpuHistory: [Double] = []

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var totalCPU: Double { processes.reduce(0) { $0 + $1.cpuPercent } }
    public var totalMemory: UInt64 { processes.reduce(0) { $0 + $1.memoryBytes } }
    public var ports: [UInt16] { Array(Set(processes.flatMap(\.ports))).sorted() }

    /// Children first, then parents, so a parent can't respawn a child we just killed.
    public var killOrder: [ProcessIdentity] {
        processes.sorted { $0.depth > $1.depth }.map(\.identity)
    }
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
