import Foundation

/// Remembers what Joy cleaned, so it can show the total and put things back. It stays on this Mac.
public struct Journal: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let date: Date
        public let title: String
        public let bytes: Int64
        /// Empty when the files were deleted right away.
        public fileprivate(set) var trashed: [Trashed]

        /// What is still in the Trash and whose old place is free.
        public var canPutBack: Bool {
            let fm = FileManager.default
            return !trashed.isEmpty && trashed.allSatisfy { fm.fileExists(atPath: $0.to.path) && !fm.fileExists(atPath: $0.from.path) }
        }
    }

    /// Newest first.
    public private(set) var entries: [Entry] = []
    static let kept = 500
    /// Entries that were dropped to keep the file small still count.
    private var older: Int64 = 0

    public init() {}

    public var total: Int64 { entries.reduce(older) { $0 + $1.bytes } }

    @discardableResult
    public mutating func add(_ title: String, bytes: Int64, trashed: [Trashed] = [], on date: Date = .now) -> Entry {
        let entry = Entry(id: UUID(), date: date, title: title, bytes: max(0, bytes), trashed: trashed)
        entries.insert(entry, at: 0)
        for old in entries.dropFirst(Self.kept) { older += old.bytes }
        entries = Array(entries.prefix(Self.kept))
        return entry
    }

    /// Moves everything from this entry back to its old place. It never replaces a file that is there now.
    public mutating func putBack(_ id: UUID) throws {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        let fm = FileManager.default
        while let item = entries[i].trashed.last {
            guard !fm.fileExists(atPath: item.from.path) else {
                throw CleanError.failed(String(localized: "There's already a new “\(item.from.lastPathComponent)” in the old place, so Joy left it alone."))
            }
            do {
                try fm.createDirectory(at: item.from.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: item.to, to: item.from)
            } catch {
                throw CleanError.failed(String(localized: "macOS didn't let Joy take it out of the Trash. Open the Trash, right-click “\(item.to.lastPathComponent)” and choose Put Back."))
            }
            entries[i].trashed.removeLast()
        }
        entries.remove(at: i)
    }

    // MARK: Saving

    public static let file = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support/Joy/cleaned.json")

    public static func load(_ file: URL = file) -> Journal {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Journal.self, from: $0) } ?? Journal()
    }

    public func save(_ file: URL = file) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
