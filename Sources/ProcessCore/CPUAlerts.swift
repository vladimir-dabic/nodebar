import Foundation

/// Decides when a process has stayed above a CPU limit long enough to warn about it.
/// Each process alerts once per spell above the limit; dropping below the limit re-arms it.
public struct CPUAlertTracker {
    public var threshold: Double
    public var duration: TimeInterval

    /// When each process first went above the limit in its current spell.
    private var hotSince: [ProcessIdentity: Date] = [:]
    private var alerted: Set<ProcessIdentity> = []

    public init(threshold: Double, duration: TimeInterval) {
        self.threshold = threshold
        self.duration = duration
    }

    /// Processes that are over the limit and have been for at least `duration`.
    public private(set) var sustained: Set<ProcessIdentity> = []

    /// Feeds one scan; returns the processes that should alert now (each only once per spell).
    public mutating func update(_ processes: [NodeProcess], now: Date = Date()) -> [NodeProcess] {
        var fresh: [NodeProcess] = []
        var stillHot: [ProcessIdentity: Date] = [:]
        var nowSustained: Set<ProcessIdentity> = []
        for p in processes where p.cpuPercent >= threshold {
            let since = hotSince[p.identity] ?? now
            stillHot[p.identity] = since
            guard now.timeIntervalSince(since) >= duration else { continue }
            nowSustained.insert(p.identity)
            if !alerted.contains(p.identity) { fresh.append(p) }
        }
        hotSince = stillHot
        sustained = nowSustained
        alerted = alerted.intersection(stillHot.keys).union(fresh.map(\.identity))
        return fresh
    }

    public mutating func reset() {
        hotSince = [:]
        alerted = []
        sustained = []
    }
}
