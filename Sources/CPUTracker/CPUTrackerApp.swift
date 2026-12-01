import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon (the .app bundle also sets LSUIElement).
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct CPUTrackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settings: AppSettings
    @StateObject private var model: TrackerModel

    init() {
        let settings = AppSettings()
        _settings = StateObject(wrappedValue: settings)
        _model = StateObject(wrappedValue: TrackerModel(settings: settings))
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(model)
                .environmentObject(settings)
        } label: {
            MenuBarLabel(groups: model.groups.count, cpu: model.totalCPU)
        }
        .menuBarExtraStyle(.window)

        Window("CPU Tracker Settings", id: "settings") {
            SettingsView()
                .environmentObject(settings)
        }
        .windowResizability(.contentSize)
    }
}

struct MenuBarLabel: View {
    let groups: Int
    let cpu: Double

    var body: some View {
        if groups == 0 {
            // Dimmed state: outline icon, no text.
            Image(systemName: "hexagon")
        } else {
            Image(systemName: "hexagon.fill")
            Text("\(groups) · \(Format.labelPercent(cpu))")
        }
    }
}

enum Format {
    /// Whole percent for the menu bar, so the label doesn't redraw on every small change.
    static func labelPercent(_ value: Double) -> String { String(format: "%.0f%%", value) }

    static func percent(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f%%", value) : String(format: "%.0f%%", value)
    }

    static func memory(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}
