import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Model
    @State private var opensAtLogin = LoginItem.isOn
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Low space means under", selection: $model.lowLimitGB) {
                ForEach(Model.limits, id: \.self) { Text("\($0) GB").tag($0) }
            }
            Toggle("Notify me when space is low", isOn: $model.notifies)
            if model.notifies, model.notificationsBlocked {
                Text("Allow Joy in System Settings → Notifications.").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Open Joy when I log in", isOn: Binding(get: { opensAtLogin }, set: setLogin))
            if App.isShared {
                Toggle("Check for updates once a day", isOn: $model.checksForUpdates)
                    .help("Also counts one active Mac, without a name or ID")
            }
            if model.claudeState == .connected {
                Button("Disconnect Claude", action: model.disconnectClaude)
                    .help("Puts your earlier Claude Code status line back")
            }
            Text("Joy \(App.version)").font(.caption).foregroundStyle(.secondary)
            if let problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }

    private func setLogin(_ on: Bool) {
        problem = nil
        do { try LoginItem.set(on) } catch { problem = error.localizedDescription }
        opensAtLogin = LoginItem.isOn // show what macOS really saved
        if on, !opensAtLogin, problem == nil { problem = "Allow Joy in System Settings → Login Items." }
    }
}
