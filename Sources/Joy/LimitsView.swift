import JoyCore
import SwiftUI

struct LimitsView: View {
    let name: String
    let limits: Limits

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if let saved = limits.savedAt {
                    Text(age(saved)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 74, alignment: .leading)
            VStack(spacing: 5) { ForEach(limits.windows) { row($0) } }
        }
    }

    private func row(_ window: Limits.Window) -> some View {
        HStack(spacing: 6) {
            Text(window.id).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
            let used = min(max(window.used ?? 0, 0), 100)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(used >= 90 ? Color.red : used >= 70 ? .orange : .accentColor)
                        .frame(width: g.size.width * used / 100)
                }
            }
            .frame(height: 5)
            Text(window.used.map { "\(Int($0.rounded()))%" } ?? "–").monospacedDigit().frame(width: 34, alignment: .trailing)
            Text(window.used == nil ? "has reset" : "until \(time(window.resets))")
                .foregroundStyle(.secondary).lineLimit(1).frame(width: 78, alignment: .trailing)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
                                             : date.formatted(.dateTime.day().month(.abbreviated))
    }

    private func age(_ date: Date) -> String {
        let minutes = Int(Date.now.timeIntervalSince(date) / 60)
        return minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago"
            : minutes < 1440 ? "\(minutes / 60) h ago" : "\(minutes / 1440) d ago"
    }
}
