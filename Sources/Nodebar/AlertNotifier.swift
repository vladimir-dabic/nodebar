import Foundation
import ProcessCore
import UserNotifications

/// Posts "process is busy" notifications with a Kill action.
final class AlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let category = "cpuAlert"
    static let killAction = "kill"

    /// Called on the main thread when the user picks Kill on a notification.
    var onKill: ((ProcessIdentity) -> Void)?

    private var center: UNUserNotificationCenter? {
        // UNUserNotificationCenter crashes outside an app bundle (e.g. `swift run`).
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }
    private var authorized = false

    func setUp() {
        guard let center else { return }
        center.delegate = self
        let kill = UNNotificationAction(identifier: Self.killAction, title: "Kill", options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [kill], intentIdentifiers: []),
        ])
    }

    /// Asks for permission the first time an alert is needed (not at launch).
    private func withAuthorization(_ body: @escaping () -> Void) {
        guard let center else { return }
        if authorized { body(); return }
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            guard granted else { return }
            self?.authorized = true
            body()
        }
    }

    func notify(_ process: NodeProcess, threshold: Double, duration: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = "\(process.command.isEmpty ? "node" : process.command) is busy"
        let project = (process.projectPath as NSString).lastPathComponent
        content.body = "\(project) · PID \(process.pid) · \(Format.percent(process.cpuPercent)) CPU, "
            + "above \(Int(threshold))% for \(Self.durationText(duration))."
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = ["pid": Int(process.pid), "startTime": String(process.identity.startTime)]
        let id = "cpu-\(process.pid)-\(process.identity.startTime)"
        withAuthorization { [weak self] in
            self?.center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(Int(seconds)) s" : "\(Int(seconds / 60)) min"
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        guard response.actionIdentifier == Self.killAction,
              let pid = response.notification.request.content.userInfo["pid"] as? Int,
              let start = (response.notification.request.content.userInfo["startTime"] as? String).flatMap(UInt64.init)
        else { return }
        let identity = ProcessIdentity(pid: pid_t(pid), startTime: start)
        DispatchQueue.main.async { [weak self] in self?.onKill?(identity) }
    }
}
