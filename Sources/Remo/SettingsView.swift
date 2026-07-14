import SwiftUI
import MacAppKit

struct SettingsView: View {
    @AppStorage("showHiddenFiles") private var showHiddenFiles = false
    @AppStorage("maxConcurrentTransfers") private var maxConcurrentTransfers = 3

    var body: some View {
        TabView {
            Form {
                Section("Transfers") {
                    Stepper("Max concurrent: \(maxConcurrentTransfers)", value: $maxConcurrentTransfers, in: 1...10)
                    Text("Limit simultaneous rclone transfers.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Files") {
                    Toggle("Show hidden files", isOn: $showHiddenFiles)
                }

                Section("General") {
                    Toggle("Launch at login", isOn: Binding(
                        get: { LoginItem.isEnabled },
                        set: { enabled in
                            if enabled { LoginItem.enable() }
                            else { LoginItem.disable() }
                        }
                    ))
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 400, height: 280)
    }
}
