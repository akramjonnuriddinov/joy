import Foundation

public enum Disk {
    public struct Space: Equatable, Sendable {
        public let free: Int64
        public let total: Int64
        public init(free: Int64, total: Int64) {
            self.free = free
            self.total = total
        }
    }

    public static func space() -> Space? {
        // A new URL each time, because URL caches these values.
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
              let free = v.volumeAvailableCapacity, let total = v.volumeTotalCapacity else { return nil }
        return Space(free: Int64(free), total: Int64(total))
    }

    /// What macOS can delete by itself when it needs room. System Settings already counts it as free.
    public static func purgeable() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let empty = v.volumeAvailableCapacity, let all = v.volumeAvailableCapacityForImportantUsage else { return 0 }
        return max(0, all - Int64(empty))
    }

    /// Space the folder really uses on disk. Links are not followed.
    public static func size(of folder: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in true }
        ) else { return 0 }
        // A single file, such as a program, has no contents to walk through.
        if let v = try? folder.resourceValues(forKeys: keys), v.isRegularFile == true { return Int64(v.totalFileAllocatedSize ?? 0) }
        var sum: Int64 = 0
        while true {
            // The pool keeps memory low in folders with hundreds of thousands of files.
            let more = autoreleasepool { () -> Bool in
                guard let file = files.nextObject() as? URL else { return false }
                if let v = try? file.resourceValues(forKeys: keys), v.isRegularFile == true {
                    sum += Int64(v.totalFileAllocatedSize ?? 0)
                }
                return true
            }
            if !more { return sum }
        }
    }
}
