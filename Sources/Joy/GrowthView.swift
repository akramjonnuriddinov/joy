import JoyCore
import SwiftUI

/// Answers "what filled my Mac?": how much each tool grew since last week. The three that grew most are always visible.
struct GrowthSection: View {
    @ObservedObject var model: Model
    let growth: History.Growth
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("What filled my Mac?").font(.headline)
                    Text("Since \(Self.day(growth.since))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(growth.total.asChange).monospacedDigit().foregroundStyle(.secondary)
                Button { model.toggleGrowth() } label: {
                    Text(model.showsGrowth ? "Close" : "All").frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .frame(width: 62)
            }
            if model.showsGrowth { list } else { rows(Array(growth.grew.prefix(3))) }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 9) {
            rows(growth.changes)
            HStack(alignment: .firstTextBaseline) {
                Text("Joy checks once a day. The sizes stay on this Mac.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(Self.text(growth), forType: .string)
                }
                .controlSize(.small)
                .help("Copies this list as text")
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .onDisappear { copied = false }
    }

    private func rows(_ changes: [History.Change]) -> some View {
        let biggest = changes.map { abs($0.bytes) }.max() ?? 1
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(changes) { change in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(change.title)
                        Spacer()
                        Text(change.bytes.asChange).monospacedDigit().foregroundStyle(.secondary)
                    }
                    GeometryReader { g in
                        Capsule().fill(change.bytes > 0 ? Color.orange : .green)
                            .frame(width: max(4, g.size.width * Double(abs(change.bytes)) / Double(biggest)))
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    static func text(_ growth: History.Growth) -> String {
        ([String(localized: "My Mac since \(day(growth.since)): \(growth.total.asChange)")]
            + growth.changes.map { "\($0.title) \($0.bytes.asChange)" }
            + ["", String(localized: "Measured by Joy: https://joyap.netlify.app/?ref=joy")]).joined(separator: "\n")
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
}

extension Int64 {
    var asChange: String { (self > 0 ? "+" : self < 0 ? "−" : "") + abs(self).asSize }
}
