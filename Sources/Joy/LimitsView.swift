import JoyCore
import SwiftUI

/// The AI limits: one card for each tool.
struct LimitsSection: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 8) {
            if let limits = model.claude {
                LimitsCard(name: "Claude", logo: Logos.claude, color: Color(red: 1, green: 0.58, blue: 0.38), limits: limits)
                    .help("Updated \(age), with your last Claude Code message")
            }
            if let limits = model.codex {
                LimitsCard(name: "Codex", logo: Logos.codex, color: .primary, limits: limits)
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
    let logo: NSImage
    let color: Color
    let limits: Limits

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(nsImage: logo).resizable().foregroundStyle(color).frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                Text(name).fontWeight(.semibold)
            }
            .frame(width: 84, alignment: .leading)
            ForEach(limits.windows) { LimitRing(window: $0, color: color).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .modifier(CardBackground())
    }
}

/// The dark background shared by the AI cards and the bottom bar.
struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content
            .background(.black.opacity(scheme == .dark ? 0.28 : 0.07), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.1)))
    }
}

private struct LimitRing: View {
    let window: Limits.Window
    let color: Color

    private var used: Double { min(max(window.used ?? 0, 0), 100) }
    private var isSession: Bool { window.id.hasSuffix("h") }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 4.5)
                if used > 0 {
                    Circle().trim(from: 0, to: used / 100)
                        .stroke(used >= 90 ? .red : color, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(window.used.map { "\(Int($0.rounded()))%" } ?? "–")
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(isSession ? "Session" : "Weekly") · \(window.id)").font(.caption)
                Text(resets).font(.caption2).foregroundStyle(.secondary)
            }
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
