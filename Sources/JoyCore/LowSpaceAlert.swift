/// Decides when to warn: once when space drops below the limit, then again only after it has clearly recovered.
public struct LowSpaceAlert: Sendable {
    private var warned = false

    public init() {}

    public mutating func shouldWarn(free: Int64, limit: Int64) -> Bool {
        if free < limit {
            defer { warned = true }
            return !warned
        }
        // 10% above the limit, so small changes around it don't cause repeated warnings.
        if free > limit + limit / 10 { warned = false }
        return false
    }
}
