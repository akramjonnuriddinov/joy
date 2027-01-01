import JoyCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: Model
    var openTools: () -> Void = {}

    @State private var contentHeight: CGFloat = 0

    /// The bottom bar and the spacing around it, which never scroll.
    private let footerHeight: CGFloat = 58

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content
                    .padding([.horizontal, .top], 14)
                    .padding(.bottom, 2)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
            }
            // Only small screens need to scroll. Elsewhere the panel is as tall as its content.
            .scrollIndicators(.never) // a visible bar would squeeze the content
            .scrollDisabled(contentHeight <= model.maxHeight - footerHeight)
            .frame(height: min(contentHeight, model.maxHeight - footerHeight))
            footer.padding(.top, 10).padding([.horizontal, .bottom], 14)
        }
        .frame(width: 400)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let space = model.space { header(space) }
            if let update = model.update { updateLine(update) }
            if let found = model.caught { CaseSection(model: model, found: found) }
            Divider()
            if !model.showsCase, let growth = model.growth {
                GrowthSection(model: model, growth: growth)
                Divider()
            }
            if LimitsSection.isNeeded(model) {
                LimitsSection(model: model)
                Divider()
            }
            // One long list at a time, so the panel fits on the screen.
            if !model.showsSystemData, !model.showsGrowth, !model.showsCase, !model.showsSettings {
                storage
                Divider()
            }
            SystemDataSection(model: model)
            Divider()
            moreTools
            if let message = model.message {
                HStack(alignment: .firstTextBaseline) {
                    note("info.circle", message).fontWeight(.medium)
                    if let undo = model.undo {
                        Spacer()
                        Button("Put back") { model.putBack(undo) }.controlSize(.small)
                    }
                }
            }
            if model.showsSettings { SettingsView(model: model) }
        }
    }

    private var moreTools: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("More tools")
                Text("Disk map, big files, duplicates, apps").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: openTools) { Text("Open").frame(maxWidth: .infinity) }
                .controlSize(.small)
                .frame(width: 62)
        }
    }

    private var storage: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Clean Up Storage").font(.headline)
                Spacer()
                if model.total > 0 { Pill(text: String(localized: "Items: \(model.found)") + " · " + model.total.asSize) }
            }
            .padding(.bottom, 8)
            ForEach(model.rows) { junk in
                Divider()
                JunkRow(junk: junk, model: model)
            }
            if !model.clean.isEmpty {
                Divider()
                note("checkmark.circle", String(localized: "Already clean: \(model.clean.map(\.title).joined(separator: ", "))"), color: .green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 9)
            }
        }
    }

    private func header(_ space: Disk.Space) -> some View {
        let used = Double(space.total - space.free) / Double(max(space.total, 1))
        return HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: "/")).resizable().frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(space.free.asSize).font(.title3.bold()).monospacedDigit()
                    Text("free of \(space.total.asSize)").foregroundStyle(.secondary)
                    Spacer()
                    Pill(text: String(localized: "\(Int((used * 100).rounded()))% used"), color: model.isLow ? .red : .primary)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(model.isLow ? Color.red : Color.accentColor).frame(width: g.size.width * used)
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
        }
    }

    private func updateLine(_ update: Updates.Release) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Joy \(update.version) is ready")
                Spacer()
                if model.updating { ProgressView().controlSize(.small) }
                Button { model.installUpdate() } label: { Text(model.updating ? "Updating…" : "Update").frame(minWidth: 50) }
                    .controlSize(.small)
                    .disabled(model.updating || model.cleaning != nil)
            }
            if let problem = model.updateProblem {
                Text(problem).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(CardBackground())
    }

    private func note(_ symbol: String, _ text: String, color: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button { model.scan() } label: {
                Label(model.scanning ? "Scanning…" : "Scan again", systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.scanning || model.cleaning != nil)
            Divider()
            Button { model.toggleSettings() } label: {
                Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity)
            }
            Divider()
            Button { NSApp.terminate(nil) } label: {
                Label("Quit", systemImage: "power").frame(maxWidth: .infinity)
            }
            .disabled(model.cleaning != nil)
        }
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
        .frame(height: 18)
        .padding(.vertical, 8)
        .modifier(CardBackground())
    }
}

private struct Pill: View {
    let text: String
    var color: Color = .primary

    var body: some View {
        Text(text).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
    }
}

/// Exactly what Clean deletes.
private struct PreviewList: View {
    let junk: Junk
    let pieces: [Piece]?

    var body: some View {
        if junk == .docker {
            Text("Docker clears it itself, with this command:").font(.caption)
            Text(verbatim: "docker builder prune --all --force").font(.caption.monospaced()).textSelection(.enabled)
        } else if let pieces {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(pieces) { piece in
                        HStack {
                            Text(piece.url.path.shortPath).lineLimit(1).truncationMode(.middle).help(piece.url.path)
                            Spacer()
                            Text(piece.size.asSize).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .frame(height: 15)
                    }
                }
                .padding(.trailing, 10)
            }
            .font(.caption)
            .frame(height: min(CGFloat(pieces.count) * 19, 114))
        } else {
            HStack { ProgressView().controlSize(.small); Text("Looking at what would go…").font(.caption) }
        }
    }
}

struct JunkRow: View {
    let junk: Junk
    @ObservedObject var model: Model
    @State private var hovering = false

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
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(junk.title)
                    Text(detail).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let size { Text(size.asSize).monospacedDigit().foregroundStyle(.secondary) }
                action.frame(width: 62)
            }
            if model.choosing == junk { ChooserView(junk: junk, model: model) }
            if junk.isSafe, model.confirming == junk, let size {
                VStack(alignment: .leading, spacing: 8) {
                    PreviewList(junk: junk, pieces: model.preview)
                    Text(junk.after).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("Delete \(size.asSize)? This can't be undone.").font(.caption)
                        Spacer()
                        Button("Cancel") { model.confirming = nil }
                        Button("Delete", role: .destructive) { model.clean(junk) }.tint(.red)
                    }
                }
                .controlSize(.small)
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 5)
        .background {
            // A little wider than the row, like a highlighted row in macOS menus.
            RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(hovering ? 0.6 : 0)).padding(.horizontal, -6)
        }
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var action: some View {
        let busy = model.cleaning != nil || model.scanning
        if model.cleaning == junk || (model.scanning && model.results[junk] == nil) {
            ProgressView().controlSize(.small)
        } else if junk.isSafe {
            // Green means it can all be made again.
            Button { model.askToClean(junk) } label: { Text("Clean").foregroundStyle(.white).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.16, green: 0.5, blue: 0.27))
                .controlSize(.small)
                .disabled((size ?? 0) == 0 || busy)
        } else {
            Button { model.toggleChooser(junk) } label: {
                Text(model.choosing == junk ? "Close" : "Choose").frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .disabled((size ?? 0) == 0 || busy)
        }
    }
}
