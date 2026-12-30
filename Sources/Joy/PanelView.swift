import JoyCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let space = model.space { header(space) }
            Divider()
            if model.claude != nil || model.codex != nil {
                if let limits = model.claude { LimitsView(name: "Claude", limits: limits) }
                if let limits = model.codex { LimitsView(name: "Codex", limits: limits) }
                Divider()
            }
            ForEach(model.rows) { JunkRow(junk: $0, model: model) }
            if !model.clean.isEmpty {
                Text("Already clean: " + model.clean.map(\.title).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let message = model.message {
                Text(message).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if model.showsSettings { SettingsView(model: model) }
            HStack {
                Button(model.scanning ? "Scanning…" : "Scan again") { model.scan() }
                    .disabled(model.scanning || model.cleaning != nil)
                Spacer()
                Button("Settings") { model.toggleSettings() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.disabled(model.cleaning != nil)
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 360)
    }

    private func header(_ space: Disk.Space) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(space.free.asSize).font(.title2.bold()).monospacedDigit()
                Text("free of \(space.total.asSize)").foregroundStyle(.secondary)
                Spacer()
                if model.isLow {
                    Label("Low", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(model.isLow ? Color.red : Color.accentColor)
                        .frame(width: g.size.width * Double(space.total - space.free) / Double(max(space.total, 1)))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
    }
}

struct JunkRow: View {
    let junk: Junk
    @ObservedObject var model: Model

    private var size: Int64? {
        if case .size(let size)? = model.results[junk] { return size }
        return nil
    }

    private var detail: String {
        if case .unavailable(let reason)? = model.results[junk] { return reason }
        return junk.explanation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(junk.isSafe ? Color.green : Color.yellow).frame(width: 8, height: 8)
                    .accessibilityLabel(junk.isSafe ? "Safe to clean" : "Choose carefully")
                VStack(alignment: .leading, spacing: 1) {
                    Text(junk.title)
                    Text(detail).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let size { Text(size.asSize).monospacedDigit().foregroundStyle(.secondary) }
                action
            }
            if model.choosing == junk { ChooserView(junk: junk, model: model) }
            if junk.isSafe, model.confirming == junk, let size {
                HStack {
                    Text("Delete \(size.asSize)? This can't be undone.").font(.caption)
                    Spacer()
                    Button("Cancel") { model.confirming = nil }
                    Button("Delete", role: .destructive) { model.clean(junk) }.tint(.red)
                }
                .controlSize(.small)
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder private var action: some View {
        if model.cleaning == junk || (model.scanning && model.results[junk] == nil) {
            ProgressView().controlSize(.small).frame(width: 58)
        } else if junk.isSafe {
            Button("Clean") { model.confirming = junk }
                .controlSize(.small)
                .frame(width: 58)
                .disabled((size ?? 0) == 0 || model.cleaning != nil || model.scanning)
        } else {
            Button(model.choosing == junk ? "Close" : "Choose") { model.toggleChooser(junk) }
                .controlSize(.small)
                .frame(width: 58)
                .disabled((size ?? 0) == 0 || model.cleaning != nil || model.scanning)
        }
    }
}
