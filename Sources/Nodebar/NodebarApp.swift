import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon (the .app bundle also sets LSUIElement).
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct NodebarApp: App {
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
            MenuBarLabel(processes: model.processCount, cpu: model.totalCPU, orphans: model.orphanCount,
                         busy: !model.busy.isEmpty)
        }
        .menuBarExtraStyle(.window)

        Window("Nodebar Settings", id: "settings") {
            SettingsView()
                .environmentObject(settings)
        }
        .windowResizability(.contentSize)
    }
}

struct MenuBarLabel: View {
    let processes: Int
    let cpu: Double
    let orphans: Int
    let busy: Bool

    var body: some View {
        Image(nsImage: MenuBarImage.make(processes: processes, cpu: cpu, orphans: orphans, busy: busy))
            .renderingMode(.original)
    }
}

/// Draws the menu bar item as one image so the process count can turn orange when there are
/// orphans. Colors resolve at draw time, so it follows light/dark menu bars.
enum MenuBarImage {
    static func make(processes: Int, cpu: Double, orphans: Int, busy: Bool = false) -> NSImage {
        let font = NSFont.menuBarFont(ofSize: 0)
        let config = NSImage.SymbolConfiguration(pointSize: font.pointSize + 1, weight: .regular)
        let symbolName = processes == 0 ? "gauge.with.dots.needle.0percent" : GaugeIcon.symbol(for: cpu)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()

        var text: NSAttributedString?
        if processes > 0 {
            let count = NSAttributedString(string: "\(processes)", attributes: [
                .font: font, .foregroundColor: orphans > 0 ? NSColor.systemOrange : NSColor.labelColor,
            ])
            let dot = NSAttributedString(string: " · ", attributes: [
                .font: font, .foregroundColor: NSColor.labelColor,
            ])
            let percent = NSAttributedString(string: Format.labelPercent(cpu), attributes: [
                .font: font, .foregroundColor: busy ? NSColor.systemRed : NSColor.labelColor,
            ])
            let joined = NSMutableAttributedString(attributedString: count)
            joined.append(dot)
            joined.append(percent)
            text = joined
        }

        let spacing: CGFloat = 4
        let textSize = text?.size() ?? .zero
        let height = max(symbol.size.height, textSize.height)
        let width = ceil(symbol.size.width + (text == nil ? 0 : spacing + textSize.width))
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let alpha: CGFloat = processes == 0 ? 0.45 : 1
            let symbolRect = NSRect(x: 0, y: (rect.height - symbol.size.height) / 2,
                                    width: symbol.size.width, height: symbol.size.height)
            let tinted = NSImage(size: symbol.size, flipped: false) { r in
                symbol.draw(in: r)
                NSColor.labelColor.withAlphaComponent(alpha).set()
                r.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: symbolRect)
            if let text {
                text.draw(at: NSPoint(x: symbol.size.width + spacing, y: (rect.height - textSize.height) / 2))
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = processes == 0
            ? "No dev processes"
            : "\(processes) dev processes, CPU \(Format.labelPercent(cpu))" + (orphans > 0 ? ", \(orphans) orphaned" : "") + (busy ? ", a process is busy" : "")
        return image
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
