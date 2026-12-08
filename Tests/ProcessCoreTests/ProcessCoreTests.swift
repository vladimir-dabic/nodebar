import XCTest
@testable import ProcessCore

final class PathsTests: XCTestCase {
    func testIsUnderRespectsFolderBoundary() {
        XCTAssertTrue(Paths.isUnder("/u/dev/app", "/u/dev"))
        XCTAssertTrue(Paths.isUnder("/u/dev", "/u/dev"))
        XCTAssertFalse(Paths.isUnder("/u/devtools/app", "/u/dev"))
    }

    func testProjectRootFindsNearestPackageJSON() {
        let files: Set = ["/u/dev/app/package.json", "/u/dev/package.json"]
        let root = Paths.projectRoot(from: "/u/dev/app/src/server", within: "/u/dev") { files.contains($0) }
        XCTAssertEqual(root, "/u/dev/app")
    }

    func testProjectRootSkipsNodeModules() {
        let files: Set = ["/u/dev/app/package.json", "/u/dev/app/node_modules/vite/package.json"]
        let root = Paths.projectRoot(from: "/u/dev/app/node_modules/vite/bin", within: "/u/dev") { files.contains($0) }
        XCTAssertEqual(root, "/u/dev/app")
    }

    func testProjectRootFallsBackToStartWithoutPackageJSON() {
        XCTAssertEqual(Paths.projectRoot(from: "/u/dev/scripts", within: "/u/dev") { _ in false }, "/u/dev/scripts")
    }
}

final class CommandFormatterTests: XCTestCase {
    func testShortensBinAndPackagePaths() {
        let p = "/u/dev/app"
        XCTAssertEqual(CommandFormatter.display(arguments: ["node", "/u/dev/app/node_modules/.bin/vite", "--port", "3000"], projectPath: p), "vite --port 3000")
        XCTAssertEqual(CommandFormatter.display(arguments: ["/opt/homebrew/bin/node", "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js", "run", "dev"], projectPath: p), "npm run dev")
        XCTAssertEqual(CommandFormatter.display(arguments: ["node", "/u/dev/app/node_modules/next/dist/bin/next", "dev"], projectPath: p), "next dev")
        XCTAssertEqual(CommandFormatter.display(arguments: ["node", "/u/dev/app/node_modules/@scope/tool/cli.js"], projectPath: p), "@scope/tool")
        XCTAssertEqual(CommandFormatter.display(arguments: ["node", "/u/dev/app/server/index.js"], projectPath: p), "server/index.js")
    }

    func testRewrittenTitleIsKept() {
        XCTAssertEqual(CommandFormatter.display(arguments: ["npm run dev"], projectPath: "/x"), "npm run dev")
    }
}

final class GroupingTests: XCTestCase {
    private func proc(_ pid: pid_t, parent: pid_t, project: String = "/u/dev/app", cpu: Double = 0) -> NodeProcess {
        NodeProcess(identity: ProcessIdentity(pid: pid, startTime: 1), ppid: parent, arguments: [], command: "",
                    cwd: project, projectPath: project, cpuPercent: cpu, memoryBytes: 0, ports: [])
    }

    func testTreeOrderAndKillOrderChildrenFirst() {
        let groups = Grouping.groups([proc(30, parent: 20), proc(10, parent: 1), proc(20, parent: 10)])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].processes.map(\.pid), [10, 20, 30])
        XCTAssertEqual(groups[0].processes.map(\.depth), [0, 1, 2])
        XCTAssertEqual(groups[0].killOrder.map(\.pid), [30, 20, 10])
    }

    func testSessionsGroupAcrossProjectsAndSumHistory() {
        let claudeA = Launcher(app: "Claude", folder: "/u/dev/a")
        var p1 = proc(1, parent: 0, project: "/u/dev/x", cpu: 2); p1.launcher = claudeA; p1.cpuHistory = [1, 2]
        var p2 = proc(2, parent: 0, project: "/u/dev/y", cpu: 3); p2.launcher = claudeA; p2.cpuHistory = [3]
        var p3 = proc(3, parent: 0, project: "/u/dev/x", cpu: 0); p3.launcher = Launcher(app: "Claude", folder: "/u/dev/b")
        let sessions = Grouping.sessions([p1, p2, p3])
        XCTAssertEqual(sessions.map(\.name), ["Claude · a", "Claude · b"])
        XCTAssertEqual(sessions[0].processes.map(\.pid), [1, 2])
        XCTAssertEqual(sessions[0].cpuHistory, [1, 5])
    }

    func testProjectsSortedByCPU() {
        let groups = Grouping.groups([proc(1, parent: 0, project: "/a", cpu: 1), proc(2, parent: 0, project: "/b", cpu: 50)])
        XCTAssertEqual(groups.map(\.path), ["/b", "/a"])
    }
}

final class ScannerHistoryTests: XCTestCase {
    func testHistoryKeepsNewestSamplesOldestFirst() {
        var history: [Double] = []
        for i in 0..<(ProcessScanner.historyLength + 5) { ProcessScanner.append(Double(i), to: &history) }
        XCTAssertEqual(history.count, ProcessScanner.historyLength)
        XCTAssertEqual(history.first, 5)
        XCTAssertEqual(history.last, Double(ProcessScanner.historyLength + 4))
    }
}

final class LauncherTests: XCTestCase {
    private func table(_ rows: [pid_t: LauncherResolver.Info]) -> (pid_t) -> LauncherResolver.Info? { { rows[$0] } }

    func testMCPStartedByClaudeShowsSessionProject() {
        let lookup = table([100: .init(name: "claude", ppid: 50, cwd: "/u/dev/bullrun")])
        let l = LauncherResolver.resolve(startingAt: 100, lookup: lookup)
        XCTAssertEqual(l?.label, "Claude · bullrun")
    }

    func testClaudeVersionNamedBinaryIsRecognizedByPath() {
        let lookup = table([100: .init(name: "2.1.334", ppid: 50, cwd: "/u/dev/klotboard",
                                       path: "/u/.local/share/claude/versions/2.1.334")])
        XCTAssertEqual(LauncherResolver.resolve(startingAt: 100, lookup: lookup)?.label, "Claude · klotboard")
    }

    func testSkipsShellAndNpmUpToTerminalUsingShellFolder() {
        let lookup = table([
            30: .init(name: "node", ppid: 20, cwd: "/u/dev/app"),      // npm run dev
            20: .init(name: "zsh", ppid: 10, cwd: "/u/dev/app"),
            10: .init(name: "login", ppid: 5, cwd: "/"),
            5: .init(name: "Terminal", ppid: 1, cwd: "/"),
        ])
        XCTAssertEqual(LauncherResolver.resolve(startingAt: 30, lookup: lookup)?.label, "Terminal · app")
    }

    func testShellStartedByClaudeIsAttributedToClaude() {
        let lookup = table([
            20: .init(name: "zsh", ppid: 10, cwd: "/u/dev/general-ideas"),
            10: .init(name: "claude", ppid: 1, cwd: "/u/dev/general-ideas"),
        ])
        XCTAssertEqual(LauncherResolver.resolve(startingAt: 20, lookup: lookup)?.label, "Claude · general-ideas")
    }

    func testOnlyWrappersFallsBackToFirstParent() {
        let lookup = table([20: .init(name: "zsh", ppid: 1, cwd: "/u/dev/x")])
        XCTAssertEqual(LauncherResolver.resolve(startingAt: 20, lookup: lookup)?.label, "zsh · x")
    }

    func testGenericProjectNamesGetParent() {
        XCTAssertEqual(Paths.displayName(forProject: "/u/dev/AI/modeler/mcp"), "modeler/mcp")
        XCTAssertEqual(Paths.displayName(forProject: "/u/dev/AI/klotboard"), "klotboard")
    }
}

final class CPUAlertTrackerTests: XCTestCase {
    private func proc(_ pid: pid_t, cpu: Double) -> NodeProcess {
        NodeProcess(identity: ProcessIdentity(pid: pid, startTime: 1), ppid: 1, arguments: [], command: "",
                    cwd: "/u/dev/app", projectPath: "/u/dev/app", cpuPercent: cpu, memoryBytes: 0, ports: [])
    }

    func testAlertsOnceAfterSustainedLoad() {
        var t = CPUAlertTracker(threshold: 80, duration: 30)
        let t0 = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(t.update([proc(1, cpu: 95)], now: t0).isEmpty)
        XCTAssertTrue(t.update([proc(1, cpu: 95)], now: t0 + 20).isEmpty)
        XCTAssertEqual(t.update([proc(1, cpu: 95)], now: t0 + 30).map(\.pid), [1])
        XCTAssertEqual(t.sustained, [ProcessIdentity(pid: 1, startTime: 1)])
        XCTAssertTrue(t.update([proc(1, cpu: 95)], now: t0 + 60).isEmpty)
    }

    func testDipBelowLimitRestartsAndRearms() {
        var t = CPUAlertTracker(threshold: 80, duration: 30)
        let t0 = Date(timeIntervalSince1970: 0)
        _ = t.update([proc(1, cpu: 95)], now: t0)
        _ = t.update([proc(1, cpu: 10)], now: t0 + 20)
        XCTAssertTrue(t.update([proc(1, cpu: 95)], now: t0 + 40).isEmpty)
        XCTAssertEqual(t.update([proc(1, cpu: 95)], now: t0 + 70).map(\.pid), [1])
        _ = t.update([proc(1, cpu: 5)], now: t0 + 80)
        XCTAssertTrue(t.sustained.isEmpty)
        _ = t.update([proc(1, cpu: 95)], now: t0 + 90)
        XCTAssertEqual(t.update([proc(1, cpu: 95)], now: t0 + 120).map(\.pid), [1])
    }
}
