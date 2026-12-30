import JoyCore
import SwiftUI

/// Answers "what is System Data?": the biggest hidden folders, in plain words. It only shows them.
struct SystemDataSection: View {
    @ObservedObject var model: Model

    /// Without the space macOS frees by itself, because that isn't really in use.
    private var total: Int64 { model.systemData.filter { $0.id != "purgeable" }.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("System Data")
                    Text("See what fills it").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.measuringSystemData { ProgressView().controlSize(.small) }
                if total > 0 { Text(total.asSize).monospacedDigit().foregroundStyle(.secondary) }
                Button { model.toggleSystemData() } label: {
                    Text(model.showsSystemData ? "Close" : "Look").frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .frame(width: 62)
            }
            if model.showsSystemData { list }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.systemData) { part in
                        if part.id != model.systemData.first?.id { Divider() }
                        row(part)
                    }
                }
            }
            .frame(height: min(CGFloat(max(model.systemData.count, 1)) * 52, 380))
            Text(model.measuringSystemData
                 ? "Measuring… macOS may ask to let Joy see other apps' data. Joy only reads sizes."
                 : "Joy only shows these and doesn't delete them. macOS counts a little differently, so its total won't match.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ part: SystemData.Part) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(part.title).lineLimit(1)
                Text(part.advice).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text(part.size.asSize).monospacedDigit().foregroundStyle(.secondary)
            Button { if let folder = part.folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) } } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(part.title) in Finder")
            .opacity(part.folder == nil ? 0 : 1)
            .disabled(part.folder == nil)
        }
        .padding(.vertical, 5)
        .padding(.trailing, 10) // room for the scroll bar
    }
}
