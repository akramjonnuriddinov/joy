import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Model
    @State private var opensAtLogin = LoginItem.isOn
    @State private var problem: String?
    @State private var restarts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Low space means under", selection: $model.lowLimitGB) {
                ForEach(Model.limits, id: \.self) { Text("\($0) GB").tag($0) }
            }
            Toggle("Notify me when space is low", isOn: $model.notifies)
            Toggle("Tell me who ate my disk", isOn: $model.catches)
                .help("When 5 GB or more disappears within an hour, Joy looks for the tool that did it. At most two messages a day.")
            if model.notifies || model.catches, model.notificationsBlocked {
                Text("Allow Joy in System Settings → Notifications.").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Open Joy when I log in", isOn: Binding(get: { opensAtLogin }, set: setLogin))
            if App.isShared {
                Toggle("Check for updates once a day", isOn: $model.checksForUpdates)
                    .help("Also counts one active Mac, without a name or ID")
            }
            Picker("Language", selection: Binding(get: { Language.current }, set: { Language.current = $0; restarts = true })) {
                ForEach(Language.all, id: \.code) { Text($0.name).tag($0.code) }
            }
            if restarts {
                HStack {
                    Text("Joy changes its language when it opens again.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open again") { App.restart() }
                }
            }
            if model.canConnectAsk {
                HStack {
                    Toggle("Let Claude Code ask Joy about my disk", isOn: Binding(get: { model.claudeCanAsk }, set: { model.setAsk($0) }))
                        .disabled(model.changingAsk)
                    if model.changingAsk { ProgressView().controlSize(.mini) }
                }
                Text("Claude can only read. When you ask it, folder names and sizes go to Claude.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
        if on, !opensAtLogin, problem == nil { problem = String(localized: "Allow Joy in System Settings → Login Items.") }
    }
}
