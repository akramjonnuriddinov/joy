import CryptoKit
import Darwin
import Foundation

/// Files with exactly the same contents.
public enum Duplicates {
    public struct Group: Identifiable, Equatable, Sendable {
        /// Oldest first. Usually that's the original.
        public let files: [DiskScan.File]
        /// What each file would really free. Copies made in Finder share their space until one of them changes.
        public let frees: [String: Int64]
        public init(files: [DiskScan.File], frees: [String: Int64]) { (self.files, self.frees) = (files, frees) }
        public var id: String { files[0].path }
        public var length: Int64 { files[0].length }
        /// Everything except the first one.
        public var spare: Int64 { files.dropFirst().reduce(0) { $0 + (frees[$1.path] ?? $1.size) } }
    }

    /// Compares sizes first, then the beginning and end, and only then the whole contents. Returns nil when stopped.
    public static func find(_ files: [DiskScan.File], progress: @escaping @Sendable (Double) -> Void = { _ in },
                            isStopped: @escaping @Sendable () -> Bool = { false }) -> [Group]? {
        func split(_ groups: [[DiskScan.File]], _ key: (DiskScan.File) -> Data?) -> [[DiskScan.File]] {
            let flat = groups.flatMap { $0 }
            let keys = Cleaner.parallel(flat) { isStopped() ? nil : key($0) }
            let all = Dictionary(grouping: zip(flat, keys).filter { $0.1 != nil }) { "\($0.0.length)-" + $0.1!.base64EncodedString() }
            return all.values.map { $0.map(\.0) }.filter { $0.count > 1 }
        }
        let sameSize = Dictionary(grouping: files, by: \.length).values.filter { $0.count > 1 }.map { $0 }
        let alike = split(sameSize) { hash($0.path, onlyEnds: true) }
        let bytes = max(1, alike.joined().reduce(0) { $0 + $1.length })
        let done = Counter()
        let same = split(alike) { file in
            hash(file.path, isStopped: isStopped) { progress(Double(done.add(Int64($0))) / Double(bytes)) }
        }
        if isStopped() { return nil }
        return same.map { group in
            let sorted = group.sorted { ($0.changed, $0.path) < ($1.changed, $1.path) }
            return Group(files: sorted, frees: Dictionary(uniqueKeysWithValues: sorted.map { ($0.path, ownSize($0.path) ?? $0.size) }))
        }
        .sorted { ($0.spare, $0.length, $1.id) > ($1.spare, $1.length, $0.id) }
    }

    /// Moves the chosen copies to the Trash. At least one file of each group always stays,
    /// and each copy is compared with that file again, byte for byte, just before it goes.
    public static func delete(_ paths: Set<String>, from groups: [Group], trash: (URL) throws -> URL? = Choices.toTrash,
                              trashed: (Trashed) -> Void = { _ in }) throws {
        var failed = 0
        for group in groups {
            let chosen = group.files.filter { paths.contains($0.path) }
            guard !chosen.isEmpty else { continue }
            guard let stays = group.files.first(where: { !paths.contains($0.path) && isFile($0.path) }) else { failed += chosen.count; continue }
            for file in chosen {
                guard isSame(file.path, stays.path) else { failed += 1; continue }
                do { if let place = try trash(file.url) { trashed(Trashed(from: file.url, to: place)) } } catch { failed += 1 }
            }
        }
        if failed > 0 { throw CleanError.failed(String(localized: "Files that changed or couldn't be moved, so Joy left them alone: \(failed)")) }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int64 = 0
        func add(_ n: Int64) -> Int64 { lock.withLock { value += n; return value } }
    }

    private static func isFile(_ path: String) -> Bool {
        var s = stat()
        return lstat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG
    }

    private static func hash(_ path: String, onlyEnds: Bool = false, isStopped: () -> Bool = { false }, read: (Int) -> Void = { _ in }) -> Data? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        _ = fcntl(file.fileDescriptor, F_NOCACHE, 1) // don't push other apps' files out of memory
        var hash = SHA256()
        if onlyEnds {
            guard let first = try? file.read(upToCount: 65_536), let end = try? file.seekToEnd() else { return nil }
            hash.update(data: first)
            guard (try? file.seek(toOffset: end > 65_536 ? end - 65_536 : 0)) != nil, let last = try? file.read(upToCount: 65_536) else { return nil }
            hash.update(data: last)
            return Data(hash.finalize())
        }
        while true {
            if isStopped() { return nil }
            let next: Data?? = autoreleasepool { try? file.read(upToCount: 1 << 20) }
            guard let next else { return nil } // a read error must never look like the end of the file
            guard let data = next, !data.isEmpty else { return Data(hash.finalize()) }
            hash.update(data: data)
            read(data.count)
        }
    }

    static func isSame(_ a: String, _ b: String) -> Bool {
        guard a != b, isFile(a), isFile(b), let x = FileHandle(forReadingAtPath: a), let y = FileHandle(forReadingAtPath: b) else { return false }
        defer { try? x.close(); try? y.close() }
        while true {
            let same: Bool? = autoreleasepool { // nil at the end of both
                guard let p = try? x.read(upToCount: 1 << 20) ?? Data(), let q = try? y.read(upToCount: 1 << 20) ?? Data(), p == q else { return false }
                return p.isEmpty ? nil : true
            }
            guard let same else { return true }
            if !same { return false }
        }
    }

    /// The part of the file that no other copy shares. nil when the disk can't tell.
    static func ownSize(_ path: String) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var answer = [UInt8](repeating: 0, count: 64)
        guard getattrlist(path, &list, &answer, answer.count, UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return nil }
        return answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 12 ? $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) : nil }
    }
}
