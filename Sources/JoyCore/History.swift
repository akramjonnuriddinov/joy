import Foundation

/// Remembers one set of sizes a day, so Joy can tell what filled the disk since last week. It stays on this Mac.
public struct History: Codable, Equatable, Sendable {
    struct Day: Codable, Equatable, Sendable {
        var used: Int64
        var sizes: [String: Int64] = [:]
    }

    public struct Change: Equatable, Identifiable, Sendable {
        /// nil means everything Joy doesn't measure.
        public let junk: Junk?
        public let bytes: Int64
        public var id: String { junk?.rawValue ?? "other" }
        public var title: String { junk?.title ?? String(localized: "Everything else") }
    }

    public struct Growth: Equatable, Sendable {
        public let since: Date
        /// How much more of the disk is used now. Negative when space was freed.
        public let total: Int64
        /// Biggest growth first, without tiny changes.
        public let changes: [Change]

        /// The first things to look at when the disk fills up.
        public var grew: [Change] { changes.filter { $0.bytes > 0 } }
        /// The tool that grew most, for the low space warning. nil when the growth is outside the tools Joy knows.
        public var culprit: Change? { grew.first.flatMap { $0.junk == nil ? nil : $0 } }
    }

    /// By day, such as "2026-12-31", so they sort by date.
    private(set) var days: [String: Day] = [:]

    static let kept = 60
    static let smallest: Int64 = 50_000_000

    public init() {}

    public func hasRecord(on date: Date, calendar: Calendar = .current) -> Bool {
        days[Self.key(date, calendar)] != nil
    }

    /// Later records on the same day replace earlier ones.
    public mutating func record(_ results: [Junk: Measurement], space: Disk.Space, on date: Date = .now, calendar: Calendar = .current) {
        let today = Self.key(date, calendar)
        var day = days[today] ?? Day(used: 0)
        day.used = space.total - space.free
        for (junk, result) in results {
            switch result {
            case .size(let size): day.sizes[junk.rawValue] = size
            case .missing: day.sizes[junk.rawValue] = 0
            case .unavailable: break // Docker isn't open: unknown, which is not the same as empty
            }
        }
        days[today] = day
        for old in days.keys.sorted().dropLast(Self.kept) { days[old] = nil }
    }

    /// Compares today with a week ago, or with the first day while Joy is newer than that. nil until there are two days.
    public func growth(on date: Date = .now, calendar: Calendar = .current) -> Growth? {
        let today = Self.key(date, calendar)
        let weekAgo = Self.key(calendar.date(byAdding: .day, value: -7, to: date) ?? date, calendar)
        let earlier = days.keys.filter { $0 < today }.sorted()
        guard let now = days[today],
              let start = earlier.last(where: { $0 <= weekAgo }) ?? earlier.first,
              let first = days[start], let since = Self.date(start, calendar) else { return nil }

        let total = now.used - first.used
        var changes: [Change] = []
        var explained: Int64 = 0
        for junk in Junk.allCases {
            // Unknown on the first day: start from the first day it was known.
            guard let size = now.sizes[junk.rawValue],
                  let before = earlier.filter({ $0 >= start }).lazy.compactMap({ days[$0]?.sizes[junk.rawValue] }).first
            else { continue }
            explained += size - before
            changes.append(Change(junk: junk, bytes: size - before))
        }
        changes.append(Change(junk: nil, bytes: total - explained))
        changes = changes.filter { abs($0.bytes) >= Self.smallest }.sorted { $0.bytes > $1.bytes }
        return Growth(since: since, total: total, changes: changes)
    }

    private static func key(_ date: Date, _ calendar: Calendar) -> String {
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    private static func date(_ key: String, _ calendar: Calendar) -> Date? {
        let n = key.split(separator: "-").compactMap { Int($0) }
        guard n.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2]))
    }
}
