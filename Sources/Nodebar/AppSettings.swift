import Foundation
import ServiceManagement

/// User settings, stored in UserDefaults.
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var watchedFolders: [String] {
        didSet { defaults.set(watchedFolders, forKey: "watchedFolders") }
    }
    /// Refresh interval while the panel is open (seconds). Closed panel uses `closedInterval`.
    @Published var openInterval: Double {
        didSet { defaults.set(openInterval, forKey: "openInterval") }
    }
    let closedInterval: Double = 5

    /// Notify when one process stays at or above `alertThreshold` % CPU for `alertDuration` seconds.
    @Published var alertsEnabled: Bool {
        didSet { defaults.set(alertsEnabled, forKey: "alertsEnabled") }
    }
    @Published var alertThreshold: Double {
        didSet { defaults.set(alertThreshold, forKey: "alertThreshold") }
    }
    @Published var alertDuration: Double {
        didSet { defaults.set(alertDuration, forKey: "alertDuration") }
    }

    @Published private(set) var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    @Published var launchAtLoginError: String?

    init() {
        watchedFolders = defaults.stringArray(forKey: "watchedFolders") ?? ["~/dev"]
        let interval = defaults.double(forKey: "openInterval")
        openInterval = interval > 0 ? interval : 2
        alertsEnabled = defaults.object(forKey: "alertsEnabled") as? Bool ?? true
        let threshold = defaults.double(forKey: "alertThreshold")
        alertThreshold = threshold > 0 ? threshold : 80
        let duration = defaults.double(forKey: "alertDuration")
        alertDuration = duration > 0 ? duration : 30
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
