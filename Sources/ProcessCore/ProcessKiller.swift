import Darwin
import CLibProc

public enum ProcessKiller {
    /// Sends `signal` only if the PID still belongs to the same process instance,
    /// so a reused PID is never hit.
    @discardableResult
    public static func send(_ signal: Int32, to identity: ProcessIdentity) -> Bool {
        guard isAlive(identity) else { return false }
        return kill(identity.pid, signal) == 0
    }

    public static func terminate(_ identities: [ProcessIdentity]) {
        identities.forEach { send(SIGTERM, to: $0) }
    }

    public static func forceKill(_ identities: [ProcessIdentity]) {
        identities.forEach { send(SIGKILL, to: $0) }
    }

    public static func isAlive(_ identity: ProcessIdentity) -> Bool {
        guard let info = LibProc.taskAllInfo(identity.pid) else { return false }
        let start = UInt64(info.pbsd.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbsd.pbi_start_tvusec)
        // A zombie still has an entry but is already dead.
        return start == identity.startTime && info.pbsd.pbi_status != UInt32(SZOMB)
    }
}
