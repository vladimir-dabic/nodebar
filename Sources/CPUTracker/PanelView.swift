import AppKit
import ProcessCore
import SwiftUI

private enum Row {
    static let project: CGFloat = 30
    static let process: CGFloat = 40
}

private enum Col {
    static let history: CGFloat = 84
    static let cpu: CGFloat = 56
    static let mem: CGFloat = 64
    static let pid: CGFloat = 56
    static let port: CGFloat = 60
    static let action: CGFloat = 78
}

struct PanelView: View {
    @EnvironmentObject private var model: TrackerModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.groups.isEmpty {
                emptyState
            } else {
                columnHeader
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.groups) { ProjectSection(group: $0) }
                    }
                }
                .frame(height: listHeight)
            }
            Divider()
            footer
        }
        .frame(width: 680)
        .background(WindowKeyObserver { model.panelOpen = $0 })
    }

    /// The window sizes to content, so give the scroll view an explicit height.
    private var listHeight: CGFloat {
        let height = model.groups.reduce(CGFloat(0)) { total, group in
            total + Row.project + (model.expanded.contains(group.id) ? CGFloat(group.processes.count) * Row.process : 0)
        }
        return min(height + 4, 480)
    }

    private var header: some View {
        HStack {
            Text("Node dev processes").font(.headline)
            Spacer()
            if !model.groups.isEmpty {
                Text("\(model.groups.count) proj · CPU \(Format.percent(model.totalCPU))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            Text("Project / command").frame(maxWidth: .infinity, alignment: .leading)
            Text("CPU history").frame(width: Col.history, alignment: .leading)
            Text("CPU").frame(width: Col.cpu, alignment: .trailing)
            Text("Mem").frame(width: Col.mem, alignment: .trailing)
            Text("PID").frame(width: Col.pid, alignment: .trailing)
            Text("Port").frame(width: Col.port, alignment: .trailing)
            Spacer().frame(width: Col.action)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "moon.zzz").font(.title2).foregroundStyle(.secondary)
            Text("No dev processes")
            Text("Watching: " + settings.watchedFolders.joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var footer: some View {
        HStack {
            Button("Settings…") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct ProjectSection: View {
    @EnvironmentObject private var model: TrackerModel
    let group: ProjectGroup

    private var isExpanded: Bool { model.expanded.contains(group.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    if isExpanded { model.expanded.remove(group.id) } else { model.expanded.insert(group.id) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .frame(width: 10)
                        Text(group.name).fontWeight(.semibold).lineLimit(1)
                        Text("\(group.processes.count)")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .background(Capsule().fill(.quaternary))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Paths.abbreviateHome(group.path))

                Button { model.revealInFinder(group.path) } label: {
                    Image(systemName: "folder").font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Open in Finder")
                .padding(.leading, 6)

                Spacer(minLength: 8)
                Sparkline(values: group.cpuHistory).frame(width: Col.history, alignment: .leading)
                Text(Format.percent(group.totalCPU)).frame(width: Col.cpu, alignment: .trailing)
                Text(Format.memory(group.totalMemory)).frame(width: Col.mem, alignment: .trailing)
                Spacer().frame(width: Col.pid)
                PortsView(ports: group.ports).frame(width: Col.port, alignment: .trailing)
                projectKillButton.frame(width: Col.action, alignment: .trailing)
            }
            .monospacedDigit()
            .padding(.horizontal, 12)
            .frame(height: Row.project)

            if isExpanded {
                ForEach(group.processes) { ProcessRow(process: $0) }
            }
            Divider().opacity(0.5)
        }
    }

    @ViewBuilder private var projectKillButton: some View {
        let stubborn = group.processes.map(\.identity).filter(model.stubborn.contains)
        if !stubborn.isEmpty {
            ForceKillButton { model.forceKill(stubborn) }
        } else if model.confirmingProject == group.id {
            Button { model.killProject(group) } label: {
                Text("Confirm?")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(Color.red))
            }
            .buttonStyle(.plain)
            .help("Click again to stop every process in this project")
        } else {
            KillButton(help: "Stop the whole project (asks to confirm)") { model.killProject(group) }
        }
    }
}

private struct ProcessRow: View {
    @EnvironmentObject private var model: TrackerModel
    let process: NodeProcess

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(process.command)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                OriginLine(process: process)
            }
            .padding(.leading, 22 + CGFloat(process.depth) * 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(tooltip)
            Sparkline(values: process.cpuHistory).frame(width: Col.history, alignment: .leading)
            Text(Format.percent(process.cpuPercent)).frame(width: Col.cpu, alignment: .trailing)
            Text(Format.memory(process.memoryBytes)).frame(width: Col.mem, alignment: .trailing)
            Text(String(process.pid)).frame(width: Col.pid, alignment: .trailing).foregroundStyle(.secondary)
            PortsView(ports: process.ports).frame(width: Col.port, alignment: .trailing)
            Group {
                if model.stubborn.contains(process.identity) {
                    ForceKillButton { model.forceKill([process.identity]) }
                } else {
                    KillButton(help: "Stop process (SIGTERM)") { model.kill(process) }
                }
            }
            .frame(width: Col.action, alignment: .trailing)
        }
        .monospacedDigit()
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: Row.process)
    }

    private var tooltip: String {
        var lines = [process.arguments.joined(separator: " "), "cwd: " + Paths.abbreviateHome(process.cwd)]
        if let launcher = process.launcher {
            lines.append("Started by: " + launcher.app + (launcher.folder.map { " in " + Paths.abbreviateHome($0) } ?? ""))
        }
        lines.append("Running for " + Format.age(since: process.startDate))
        if process.isOrphan { lines.append("Orphan: whatever started it has exited.") }
        return lines.joined(separator: "\n")
    }
}

/// "← Claude · bullrun · 7d" plus an orphan badge: which session a process belongs to.
private struct OriginLine: View {
    let process: NodeProcess

    private var isOld: Bool { Date().timeIntervalSince(process.startDate) > 24 * 3600 }

    var body: some View {
        HStack(spacing: 4) {
            if let launcher = process.launcher {
                Text("← " + launcher.label).lineLimit(1).truncationMode(.tail)
                Text("·")
            }
            Text(Format.age(since: process.startDate))
                .foregroundColor(isOld ? .orange : nil)
            if process.isOrphan {
                Text("orphan")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .background(Capsule().fill(Color.orange))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Small CPU chart: newest sample on the right. The scale is the largest sample (at least 10%),
/// so an idle process stays a flat line instead of magnifying noise.
private struct Sparkline: View {
    let values: [Double]

    private var summary: String {
        guard !values.isEmpty else { return "Collecting samples…" }
        let avg = values.reduce(0, +) / Double(values.count)
        return "Last \(values.count) samples: avg \(Format.percent(avg)), max \(Format.percent(values.max() ?? 0))"
    }

    var body: some View {
        Canvas { ctx, size in
            let baseline = Path { $0.move(to: CGPoint(x: 0, y: size.height - 0.5)); $0.addLine(to: CGPoint(x: size.width, y: size.height - 0.5)) }
            ctx.stroke(baseline, with: .color(.secondary.opacity(0.25)), lineWidth: 1)
            guard values.count > 1 else { return }

            let top = max(values.max() ?? 0, 10)
            let step = size.width / CGFloat(ProcessScanner.historyLength - 1)
            let startX = size.width - CGFloat(values.count - 1) * step
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: startX + CGFloat(i) * step,
                        y: size.height - 1 - CGFloat(min(values[i] / top, 1)) * (size.height - 2))
            }
            var line = Path()
            line.move(to: point(0))
            for i in 1..<values.count { line.addLine(to: point(i)) }
            var area = line
            area.addLine(to: CGPoint(x: point(values.count - 1).x, y: size.height))
            area.addLine(to: CGPoint(x: startX, y: size.height))
            area.closeSubpath()

            let hot = (values.last ?? 0) >= 80
            let color: Color = hot ? .red : .accentColor
            ctx.fill(area, with: .color(color.opacity(0.18)))
            ctx.stroke(line, with: .color(color), lineWidth: 1.2)
        }
        .frame(height: 16)
        .padding(.trailing, 8)
        .help(summary)
    }
}

private struct PortsView: View {
    @EnvironmentObject private var model: TrackerModel
    let ports: [UInt16]

    var body: some View {
        if let first = ports.first {
            Button(":\(first)" + (ports.count > 1 ? "+" : "")) { model.openInBrowser(port: first) }
                .buttonStyle(.link)
                .help(ports.map { "http://localhost:\($0)" }.joined(separator: "\n"))
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

private struct KillButton: View {
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark.circle") }
            .buttonStyle(.borderless)
            .help(help)
    }
}

private struct ForceKillButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Force kill")
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.red))
        }
        .buttonStyle(.plain)
        .help("Process didn't stop after SIGTERM. Send SIGKILL.")
    }
}

/// Reports whether the menu bar panel window is open (key), to switch refresh speed.
private struct WindowKeyObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onChange = onChange
        // Runs on every panel update (rows added/removed, project expanded/collapsed).
        DispatchQueue.main.async { view.fitWindowToContent() }
    }

    final class ObserverView: NSView {
        var onChange: ((Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.onChange?(true)
            })
            tokens.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.onChange?(false)
            })
            DispatchQueue.main.async { [weak self] in
                self?.onChange?(window.isKeyWindow)
                self?.fitWindowToContent()
            }
        }

        /// This view backs the whole panel, so its size is the panel's real size. Whenever it
        /// changes (rows added/removed, project expanded/collapsed), fit the window to it.
        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            if changed { DispatchQueue.main.async { [weak self] in self?.fitWindowToContent() } }
        }

        /// MenuBarExtra windows grow but don't shrink when their content gets shorter, which
        /// leaves an empty strip above the header. Resize the window to the panel's height,
        /// keeping the top edge pinned under the menu bar.
        func fitWindowToContent() {
            guard let window, let content = window.contentView, bounds.height > 0 else { return }
            let extra = content.frame.height - bounds.height
            guard abs(extra) > 0.5 else { return }
            var frame = window.frame
            frame.origin.y += extra
            frame.size.height -= extra
            window.setFrame(frame, display: true)
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}
