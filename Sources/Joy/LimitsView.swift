import JoyCore
import SwiftUI

/// "AI Usage": one card for each tool, side by side.
struct LimitsSection: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("AI Usage").fontWeight(.semibold)
                Spacer()
                Text("Updated \(age)").font(.caption).foregroundStyle(.secondary)
                    .help("Codex is live. Claude's numbers come from your last Claude Code message.")
                Button { model.refreshLimits(now: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Refresh")
                    .accessibilityLabel("Refresh AI usage")
            }
            HStack(spacing: 10) {
                if let limits = model.claude {
                    LimitsCard(name: "Claude", symbol: "asterisk", color: Color(red: 1, green: 0.58, blue: 0.38), limits: limits)
                }
                if let limits = model.codex {
                    LimitsCard(name: "Codex", symbol: "command", color: .primary, tinted: false, limits: limits)
                }
            }
        }
    }

    private var age: String {
        guard let saved = model.claude?.savedAt else { return "just now" }
        let minutes = Int(Date.now.timeIntervalSince(saved) / 60)
        return minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago"
            : minutes < 1440 ? "\(minutes / 60) h ago" : "\(minutes / 1440) d ago"
    }
}

private struct LimitsCard: View {
    let name: String
    let symbol: String
    let color: Color
    /// Without a tint, the card gets the same dark background as the bottom bar.
    var tinted = true
    let limits: Limits

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: symbol).fontWeight(.bold).foregroundStyle(color).accessibilityHidden(true)
                Text(name).fontWeight(.semibold)
            }
            HStack(spacing: 0) {
                ForEach(limits.windows) { LimitRing(window: $0, color: color).frame(maxWidth: .infinity) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .modifier(CardBackground(tint: tinted ? color : nil))
    }
}

struct CardBackground: ViewModifier {
    var tint: Color?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content
            .background(tint?.opacity(0.07) ?? .black.opacity(scheme == .dark ? 0.28 : 0.07), in: shape)
            .overlay(shape.strokeBorder((tint ?? .primary).opacity(tint == nil ? 0.1 : 0.18)))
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
                Circle().stroke(.quaternary, lineWidth: 5)
                if used > 0 {
                    Circle().trim(from: 0, to: used / 100)
                        .stroke(used >= 90 ? .red : color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(window.used.map { "\(Int($0.rounded()))%" } ?? "–").font(.callout.bold()).monospacedDigit()
            }
            .frame(width: 48, height: 48)
            .padding(.bottom, 5)
            Text("\(isSession ? "Session" : "Weekly") · \(window.id)").font(.caption)
            Text(resets).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// A session ends within hours, so the time matters. A week needs the day, except on its last day.
    private var resets: String {
        if window.used == nil { return "Has reset" }
        return isSession || Calendar.current.isDateInToday(window.resets)
            ? "Resets at " + window.resets.formatted(date: .omitted, time: .shortened)
            : "Resets " + window.resets.formatted(.dateTime.day().month(.abbreviated))
    }
}
