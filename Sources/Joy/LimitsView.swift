import JoyCore
import SwiftUI

/// One card with a row of rings for each AI tool.
struct LimitsCard: View {
    let claude: Limits?
    let codex: Limits?

    var body: some View {
        VStack(spacing: 10) {
            if let claude {
                LimitsRow(name: "Claude", symbol: "asterisk", color: Color(red: 0.85, green: 0.6, blue: 0.46), limits: claude)
            }
            if claude != nil, codex != nil { Divider() }
            if let codex {
                LimitsRow(name: "Codex", symbol: "command", color: .primary, limits: codex)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct LimitsRow: View {
    let name: String
    let symbol: String
    let color: Color
    let limits: Limits

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                    Text(name).fontWeight(.semibold)
                }
                Text(limits.savedAt.map { "Updated \(age($0))" } ?? "Usage limits")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(limits.windows) { LimitRing(window: $0, color: color) }
        }
    }

    private func age(_ date: Date) -> String {
        let minutes = Int(Date.now.timeIntervalSince(date) / 60)
        return minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago"
            : minutes < 1440 ? "\(minutes / 60) h ago" : "\(minutes / 1440) d ago"
    }
}

private struct LimitRing: View {
    let window: Limits.Window
    let color: Color

    private var used: Double { min(max(window.used ?? 0, 0), 100) }
    private var isSession: Bool { window.id.hasSuffix("h") }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 4)
                // At 0% the round line end still shows a small dot at the top.
                Circle().trim(from: 0, to: max(used / 100, 0.001))
                    .stroke(used >= 90 ? .red : color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(window.used.map { "\(Int($0.rounded()))%" } ?? "–")
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
            }
            .frame(width: 40, height: 40)
            .padding(.bottom, 3)
            Text(isSession ? "Session" : "Weekly").font(.caption)
            Text(window.used == nil ? "Has reset" : resets).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 54)
        .accessibilityElement(children: .combine)
    }

    /// A session ends within hours, so the time matters. A week needs the day, except on its last day.
    private var resets: String {
        isSession || Calendar.current.isDateInToday(window.resets)
            ? window.resets.formatted(date: .omitted, time: .shortened)
            : window.resets.formatted(.dateTime.day().month(.abbreviated))
    }
}
