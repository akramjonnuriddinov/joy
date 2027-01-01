import JoyCore
import SwiftUI

/// The AI limits: one card for each tool this Mac has.
struct LimitsSection: View {
    @ObservedObject var model: Model

    /// False when there is nothing to show, so the panel doesn't leave a gap.
    static func isNeeded(_ model: Model) -> Bool {
        if model.claudeState != .notInstalled { return true }
        switch model.codex {
        case .limits, .signedOut: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            claude
            codex
        }
    }

    @ViewBuilder private var claude: some View {
        let color = Color(red: 1, green: 0.58, blue: 0.38)
        if let limits = model.claude {
            LimitsCard(name: "Claude", logo: Logos.claude, color: color, limits: limits)
                .help("Updated \(age), with your last Claude Code message")
        } else if model.claudeState == .connected {
            ConnectCard(name: "Claude", logo: Logos.claude, color: color,
                        text: String(localized: "Connected. Send a message in Claude Code to see your limits."))
        } else if model.claudeState == .notConnected {
            ConnectCard(name: "Claude", logo: Logos.claude, color: color,
                        text: String(localized: "Adds Joy to Claude Code's status line. Yours stays the same."),
                        button: String(localized: "Connect"), action: model.connectClaude)
        }
    }

    @ViewBuilder private var codex: some View {
        if case .limits(let limits)? = model.codex {
            LimitsCard(name: "Codex", logo: Logos.codex, color: .primary, limits: limits)
        } else if model.codex == .signedOut {
            ConnectCard(name: "Codex", logo: Logos.codex, color: .primary,
                        text: model.signingIn ? String(localized: "Finish signing in in your browser.") : String(localized: "Opens Codex's own sign-in page."),
                        button: model.signingIn ? String(localized: "Waiting…") : String(localized: "Connect"), action: model.signInCodex)
        }
    }

    private var age: String {
        guard let saved = model.claude?.savedAt else { return String(localized: "just now") }
        let minutes = Int(Date.now.timeIntervalSince(saved) / 60)
        return minutes < 1 ? String(localized: "just now") : minutes < 60 ? String(localized: "\(minutes) min ago")
            : minutes < 1440 ? String(localized: "\(minutes / 60) h ago") : String(localized: "\(minutes / 1440) d ago")
    }
}

private struct ToolName: View {
    let name: String
    let logo: Image
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            logo.resizable().scaledToFit().foregroundStyle(color).frame(width: 20, height: 20).accessibilityHidden(true)
            Text(name).fontWeight(.semibold)
        }
        .frame(width: 84, alignment: .leading)
    }
}

private struct ConnectCard: View {
    let name: String
    let logo: Image
    let color: Color
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            ToolName(name: name, logo: logo, color: color)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let button {
                Button(action: action) { Text(button).frame(width: 52) }.controlSize(.small)
            }
        }
        .frame(minHeight: 38)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(CardBackground())
    }
}

private struct LimitsCard: View {
    let name: String
    let logo: Image
    let color: Color
    let limits: Limits

    var body: some View {
        HStack(spacing: 8) {
            ToolName(name: name, logo: logo, color: color)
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
                Text(verbatim: (isSession ? String(localized: "Session") : String(localized: "Weekly")) + " · " + window.id).font(.caption)
                Text(resets).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// A session ends within hours, so the time matters. A week needs the day, except on its last day.
    private var resets: String {
        if window.used == nil { return String(localized: "Has reset") }
        return isSession || Calendar.current.isDateInToday(window.resets)
            ? String(localized: "Resets at \(window.resets.formatted(date: .omitted, time: .shortened))")
            : String(localized: "Resets \(window.resets.formatted(.dateTime.day().month(.abbreviated)))")
    }
}
