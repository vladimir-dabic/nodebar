import Foundation
import ProcessCore

// Debug CLI: prints what the menu bar app would show.
// Usage: cpu-tracker-scan [folder ...]   (default: ~/dev)
let folders = CommandLine.arguments.count > 1 ? Array(CommandLine.arguments.dropFirst()) : ["~/dev"]
let scanner = ProcessScanner(watchedFolders: folders)

_ = scanner.scan()                 // first sample only primes CPU counters
Thread.sleep(forTimeInterval: 1)

let start = DispatchTime.now()
let groups = scanner.scan()
let micros = (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1000

for g in groups {
    print(String(format: "%@  (%@)  CPU %.1f%%  MEM %.0f MB  ports %@",
                 g.name, Paths.abbreviateHome(g.path), g.totalCPU,
                 Double(g.totalMemory) / 1_048_576, g.ports.map(String.init).joined(separator: ",")))
    for p in g.processes {
        let age = Int(Date().timeIntervalSince(p.startDate) / 60)
        print(String(format: "  %@%-7d %5.1f%% %6.0f MB  %@  %@   ← %@ · %dmin%@",
                     String(repeating: "  ", count: p.depth), p.pid, p.cpuPercent,
                     Double(p.memoryBytes) / 1_048_576,
                     p.ports.map(String.init).joined(separator: ","), p.command,
                     p.launcher?.label ?? "?", age, p.isOrphan ? " ORPHAN" : ""))
    }
}
if groups.isEmpty { print("No node processes under \(folders.joined(separator: ", "))") }
print("scan took \(micros) µs")
