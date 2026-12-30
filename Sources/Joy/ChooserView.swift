import ImageIO
import JoyCore
import SwiftUI

/// The list under "Choose": tick items, then delete them.
struct ChooserView: View {
    let junk: Junk
    @ObservedObject var model: Model

    private var free: [Choice] { (model.choices ?? []).filter { $0.locked == nil } }
    private var chosenSize: Int64 { free.filter { model.selected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let choices = model.choices {
                if choices.isEmpty {
                    Text("Nothing here").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) { ForEach(choices) { row($0) } }.padding(.trailing, 10)
                    }
                    .frame(height: min(CGFloat(choices.count) * 42, 168))
                    footer
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Measuring each item…").font(.caption) }
            }
        }
        .controlSize(.small)
        .padding(8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .disabled(model.cleaning != nil)
    }

    private func row(_ choice: Choice) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { model.selected.contains(choice.id) },
                set: { on in model.select(choice.id, on) }
            )) {
                HStack(spacing: 8) {
                    if let preview = choice.preview { Thumbnail(url: preview) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(choice.title).lineLimit(1)
                        Text(choice.locked ?? choice.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(choice.locked != nil)
            Spacer()
            if let preview = choice.preview {
                Button { NSWorkspace.shared.activateFileViewerSelecting([preview]) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
            }
            Text(choice.size.asSize).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(height: 36)
    }

    @ViewBuilder private var footer: some View {
        if model.confirming == junk {
            Text(junk != .simulators ? "Move \(chosenSize.asSize) to the Trash?"
                                : "Delete \(chosenSize.asSize)? This can't be undone.").font(.caption)
            HStack {
                Spacer()
                Button("Cancel") { model.confirming = nil }
                Button(junk != .simulators ? "Move to Trash" : "Delete", role: .destructive) { model.deleteSelected() }
            }
        } else {
            HStack {
                let all = model.selected.count == free.count && !free.isEmpty
                Button(all ? "Select none" : "Select all") { model.selectAll(!all) }.buttonStyle(.borderless)
                Spacer()
                Button(model.selected.isEmpty ? "Delete" : "Delete \(model.selected.count) (\(chosenSize.asSize))") {
                    model.confirming = junk
                }
                .disabled(model.selected.isEmpty)
            }
        }
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() }
        }
        .frame(width: 32, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) { Self.load(url) }.value
        }
    }

    private nonisolated static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
        ] as CFDictionary)
    }
}
