import AppKit
import ProcessCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section("Watched folders") {
                ForEach(settings.watchedFolders, id: \.self) { folder in
                    HStack {
                        Image(systemName: "folder")
                        Text(folder)
                        Spacer()
                        Button(role: .destructive) {
                            settings.watchedFolders.removeAll { $0 == folder }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .disabled(settings.watchedFolders.count == 1)
                        .help("Remove")
                    }
                }
                Button("Add folder…", action: addFolder)
                Text("A node process is tracked when its script or working folder is inside one of these folders.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Refresh") {
                Picker("While the panel is open", selection: $settings.openInterval) {
                    Text("1 s").tag(1.0)
                    Text("2 s").tag(2.0)
                    Text("5 s").tag(5.0)
                }
                Text("While closed: every \(Int(settings.closedInterval)) s. Ports refresh every 10 s.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("CPU alerts") {
                Toggle("Notify when a process stays busy", isOn: $settings.alertsEnabled)
                Picker("CPU at or above", selection: $settings.alertThreshold) {
                    Text("50%").tag(50.0)
                    Text("80%").tag(80.0)
                    Text("100% (one full core)").tag(100.0)
                    Text("200%").tag(200.0)
                }
                .disabled(!settings.alertsEnabled)
                Picker("For at least", selection: $settings.alertDuration) {
                    Text("30 s").tag(30.0)
                    Text("1 min").tag(60.0)
                    Text("2 min").tag(120.0)
                    Text("5 min").tag(300.0)
                }
                .disabled(!settings.alertsEnabled)
                Text("You get one notification per busy spell, with a Kill button. The CPU in the menu bar turns red while a process is over the limit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if let error = settings.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = Paths.abbreviateHome(url.path)
        if !settings.watchedFolders.contains(path) { settings.watchedFolders.append(path) }
    }
}
