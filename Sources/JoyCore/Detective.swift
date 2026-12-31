import Foundation

/// Notices when free space suddenly drops. Joy then measures its tools again to see which one did it.
public struct Detective: Sendable {
    /// Smaller drops are everyday work.
    public static let drop: Int64 = 5_000_000_000
    static let window: TimeInterval = 3600
    static let calm: Int64 = 300_000_000

    private var samples: [(date: Date, free: Int64)] = []

    public init() {}

    /// Called once a minute.
    public mutating func see(free: Int64, at date: Date = .now) {
        samples.append((date, free))
        samples.removeAll { date.timeIntervalSince($0.date) > Self.window || $0.date > date }
    }

    /// How much space disappeared in the last hour, and since when. nil for small drops.
    public var missing: (bytes: Int64, since: Date)? {
        guard let now = samples.last, let top = samples.last(where: { s in s.free == samples.map(\.free).max() }),
              top.free - now.free >= Self.drop else { return nil }
        return (top.free - now.free, top.date)
    }

    /// Waits until the tool has finished writing, so the case names the full amount. A drop that never calms down is taken after 50 minutes.
    public var isReady: Bool {
        guard let missing, let now = samples.last else { return false }
        if now.date.timeIntervalSince(missing.since) > 3000 { return true }
        guard let earlier = samples.last(where: { now.date.timeIntervalSince($0.date) >= 110 }) else { return false }
        return earlier.free - now.free < Self.calm
    }

    /// The case is written down, so the same drop isn't reported twice.
    public mutating func close() { samples = samples.suffix(1) }
}

/// Who ate the disk.
public struct Case: Codable, Equatable, Sendable {
    /// nil when the space went somewhere Joy doesn't measure. Joy says so and never guesses.
    public let suspect: Junk?
    public let bytes: Int64
    /// The suspect grew between this moment and `found`.
    public let since: Date
    public let found: Date
    /// Growth since last week, when that is clearly more than this case.
    public private(set) var earlier: Earlier?

    public struct Earlier: Codable, Equatable, Sendable {
        public let bytes: Int64
        public let since: Date
        public init(bytes: Int64, since: Date) { (self.bytes, self.since) = (bytes, since) }
    }

    public init(suspect: Junk?, bytes: Int64, since: Date, found: Date, earlier: Earlier? = nil) {
        (self.suspect, self.bytes, self.since, self.found, self.earlier) = (suspect, bytes, since, found, earlier)
    }

    /// Compares two measurements. A tool is only named when it explains at least half of the missing space.
    public static func solve(missing: (bytes: Int64, since: Date), before: [Junk: Measurement], measuredAt: Date,
                             after: [Junk: Measurement], now: Date = .now) -> Case {
        let grew = Junk.allCases.compactMap { junk -> (junk: Junk, bytes: Int64)? in
            guard let old = before[junk]?.known, let new = after[junk]?.known, new > old else { return nil }
            return (junk, new - old)
        }
        if let top = grew.max(by: { $0.bytes < $1.bytes }), top.bytes >= missing.bytes / 2 {
            return Case(suspect: top.junk, bytes: top.bytes, since: measuredAt, found: now)
        }
        return Case(suspect: nil, bytes: missing.bytes, since: missing.since, found: now)
    }

    public func with(_ growth: History.Growth?) -> Case {
        var copy = self
        if let suspect, let growth, let week = growth.changes.first(where: { $0.junk == suspect }), week.bytes > bytes / 4 * 5 {
            copy.earlier = Earlier(bytes: week.bytes, since: growth.since)
        }
        return copy
    }
}

private extension Measurement {
    /// A closed Docker is unknown, which is not the same as empty.
    var known: Int64? {
        switch self {
        case .size(let size): size
        case .missing: 0
        case .unavailable: nil
        }
    }
}
