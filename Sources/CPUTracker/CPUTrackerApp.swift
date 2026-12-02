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
            // Dimmed gauge: nothing running.
            Image(nsImage: GaugeIcon.dimmed)
        } else {
            Image(systemName: GaugeIcon.symbol(for: cpu))
            Text("\(groups) · \(Format.labelPercent(cpu))")
        }
    }
}

/// Menu bar gauge whose needle follows the total CPU of dev processes.
enum GaugeIcon {
    /// Total CPU can go above 100% on multi-core machines.
    static func symbol(for cpu: Double) -> String {
        switch cpu {
        case ..<5: return "gauge.with.dots.needle.0percent"
        case ..<25: return "gauge.with.dots.needle.33percent"
        case ..<75: return "gauge.with.dots.needle.67percent"
        default: return "gauge.with.dots.needle.100percent"
        }
    }

    /// Template image drawn at reduced alpha, so the menu bar renders it dimmed in light and dark mode.
    static let dimmed: NSImage = {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let base = NSImage(systemSymbolName: "gauge.with.dots.needle.0percent",
                                 accessibilityDescription: "No dev processes")?
            .withSymbolConfiguration(config) else { return NSImage() }
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.45)
            return true
        }
        image.isTemplate = true
        return image
    }()
}

enum Format {
    /// Whole percent for the menu bar, so the label doesn't redraw on every small change.
    static func labelPercent(_ value: Double) -> String { String(format: "%.0f%%", value) }

    static func percent(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f%%", value) : String(format: "%.0f%%", value)
    }

    /// Compact age: "now", "12m", "5h", "7d".
    static func age(since date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86400))d"
        }
    }

    static func memory(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}
