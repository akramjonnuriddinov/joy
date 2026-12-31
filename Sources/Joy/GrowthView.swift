import JoyCore
import SwiftUI

/// Answers "what filled my Mac?": how much each tool grew since last week. The three that grew most are always visible.
struct GrowthSection: View {
    @ObservedObject var model: Model
    @State private var copied = false

    private var growth: History.Growth? { model.growth }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("What filled my Mac?").font(.headline)
                    Text(growth.map { "Since \(Self.day($0.since))" } ?? "Below is what takes space today. From tomorrow, Joy also shows what grew.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if let growth {
                    Text(growth.total.asChange).monospacedDigit().foregroundStyle(.secondary)
                    Button { model.toggleGrowth() } label: {
                        Text(model.showsGrowth ? "Close" : "All").frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .frame(width: 62)
                }
            }
            if let growth {
                if model.showsGrowth {
                    list(growth)
                } else if growth.grew.isEmpty {
                    Text("Nothing grew much.").font(.caption).foregroundStyle(.secondary)
                } else {
                    rows(Array(growth.grew.prefix(3)))
                }
            }
        }
    }

    private func list(_ growth: History.Growth) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if growth.changes.isEmpty { Text("Almost nothing changed.").foregroundStyle(.secondary) }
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
        (["My Mac since \(day(growth.since)): \(growth.total.asChange)"]
            + growth.changes.map { "\($0.title) \($0.bytes.asChange)" }
            + ["", "Measured by Joy: https://joyap.netlify.app/?ref=joy"]).joined(separator: "\n")
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
}

extension Int64 {
    var asChange: String { (self > 0 ? "+" : self < 0 ? "−" : "") + abs(self).asSize }
}
