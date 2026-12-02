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
