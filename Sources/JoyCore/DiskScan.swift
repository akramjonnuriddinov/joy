import CoreGraphics
import Darwin
import Foundation

/// One look at a folder and everything in it. The map, the biggest files and the duplicate finder all use it. It only reads.
public struct DiskScan: Sendable {
    public struct Node: Identifiable, Equatable, Sendable {
        public enum Kind: Sendable { case folder, file, rest }
        public let name: String
        public let size: Int64
        public let kind: Kind
        /// Biggest first. Empty for files, for app bundles and for folders without a big part.
        public let children: [Node]
        public var id: String { kind == .rest ? "…" : name }

        public init(name: String, size: Int64, kind: Kind, children: [Node] = []) {
            (self.name, self.size, self.kind, self.children) = (name, size, kind, children)
        }
    }

    public struct File: Identifiable, Equatable, Sendable {
        public let path: String
        /// What it really uses on the disk.
        public let size: Int64
        /// How long it is.
        public let length: Int64
        public let changed: Date
        public var id: String { path }
        public var url: URL { URL(fileURLWithPath: path) }
    }

    public let root: URL
    public let tree: Node
    /// Biggest first.
    public let biggest: [File]
    /// Your own files that are big enough to look for copies of.
    public let candidates: [File]
    /// Folders macOS didn't let Joy read.
    public let blocked: [String]
    public let files: Int

    static let kept = 100
    static let smallestCopy: Int64 = 1_000_000

    /// `smallest`: smaller parts are put together as one, so the map stays fast. `skipped`: full paths to leave out. Returns nil when stopped.
    public static func run(_ root: URL, smallest: Int64 = 20_000_000, skipped: Set<String> = [], progress: @escaping @Sendable (Int) -> Void = { _ in },
                           isStopped: @escaping @Sendable () -> Bool = { false }) -> DiskScan? {
        let shared = Shared(progress: progress, isStopped: isStopped)
        // "Library" and similar folders hold most files, so their parts are read at the same time too.
        let split = Set([root.path] + ["Library", "Library/Application Support", "Library/Containers", "Library/Caches", "Developer", "Documents"].map { root.path + "/" + $0 })
        let top = Walk.children(root.path, shared)
        var units: [String] = []
        func expand(_ path: String) {
            for child in Walk.children(path, shared).folders {
                let full = path + "/" + child
                if skipped.contains(full) { continue }
                if split.contains(full) { expand(full) } else { units.append(full) }
            }
        }
        expand(root.path)
        let private_ = units.map { Walk.isPrivate($0, under: root.path) }
        let results = Cleaner.parallel(Array(units.indices)) { i in Walk.run(units[i], isPrivate: private_[i], smallest: smallest, shared) }
        if isStopped() { return nil }

        var nodes: [String: [Node]] = [:]
        var biggest: [File] = [], candidates: [File] = [], count = 0
        for (path, result) in zip(units, results) {
            nodes[(path as NSString).deletingLastPathComponent, default: []].append(result.node)
            biggest += result.biggest; candidates += result.candidates; count += result.files
        }
        func build(_ path: String) -> Node {
            let own = path == root.path ? top : Walk.children(path, shared)
            var parts = nodes[path] ?? []
            for folder in own.folders where split.contains(path + "/" + folder) && !skipped.contains(path + "/" + folder) { parts.append(build(path + "/" + folder)) }
            // The home folder itself can be a repository of settings files.
            let isPrivate = Walk.isPrivate(path, under: root.path) || path != NSHomeDirectory() && Walk.isCode(path)
            for file in own.files {
                count += 1
                parts.append(Node(name: (file.path as NSString).lastPathComponent, size: file.size, kind: .file))
                biggest.append(file)
                if !isPrivate, Walk.canHaveCopy(file) { candidates.append(file) }
            }
            return Walk.folder((path as NSString).lastPathComponent, parts, smallest: smallest)
        }
        let tree = build(root.path)
        return DiskScan(root: root, tree: tree, biggest: Array(biggest.sorted { $0.size > $1.size }.prefix(kept)),
                        candidates: candidates, blocked: shared.blocked.sorted(), files: count)
    }

    /// What several threads write to.
    fileprivate final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var links: Set<UInt64> = []
        private(set) var blocked: Set<String> = []
        private var count = 0
        private let progress: @Sendable (Int) -> Void
        let isStopped: @Sendable () -> Bool

        init(progress: @escaping @Sendable (Int) -> Void, isStopped: @escaping @Sendable () -> Bool) {
            (self.progress, self.isStopped) = (progress, isStopped)
        }

        /// A file with several names is stored once, so it's counted once.
        func isFirst(_ inode: UInt64) -> Bool { lock.withLock { links.insert(inode).inserted } }
        func block(_ path: String) { lock.withLock { _ = blocked.insert(path) } }
        func add(_ files: Int) { progress(lock.withLock { count += files; return count }) }
    }

    fileprivate enum Walk {
        struct Result { let node: Node; let biggest: [File]; let candidates: [File]; let files: Int }

        /// In the cloud only: nothing on this disk, and reading it would start a download.
        static let dataless: UInt32 = 0x4000_0000
        /// Folders that look like one file in Finder.
        static let bundles: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band",
                                           "xcarchive", "xcodeproj", "xcworkspace", "framework", "bundle", "sparsebundle", "pkg", "rtfd", "pages", "numbers", "key", "avd"]
        static let made: Set<String> = ["node_modules", "target", "build", "dist", "Pods", "vendor", "DerivedData", "venv"]

        static func isPrivate(_ name: String) -> Bool {
            name.hasPrefix(".") || made.contains(name) || bundles.contains((name as NSString).pathExtension.lowercased())
        }

        /// Copies are only looked for among your own files, never inside apps, projects' downloads or the Library.
        static func isPrivate(_ path: String, under root: String) -> Bool {
            let parts = path.dropFirst(root.count).split(separator: "/").map(String.init)
            return path.hasPrefix(NSHomeDirectory() + "/Library") || parts.first == "Library" || parts.contains(where: isPrivate)
        }

        /// Code projects, SDKs and package folders have many equal files, and each one is needed where it is.
        private static let recipes = [".git", "package.json", "go.mod", "Cargo.toml", "pubspec.yaml", "composer.json", "Package.swift", "build.gradle",
                                      "build.gradle.kts", "settings.gradle", "pom.xml", "pyproject.toml", "requirements.txt", "Gemfile", "Podfile",
                                      "CMakeLists.txt", "Makefile", "pyvenv.cfg", "conda-meta", "source.properties"]

        static func isCode(_ path: String) -> Bool {
            path.hasSuffix("/go/pkg") || recipes.contains { access(path + "/" + $0, F_OK) == 0 }
        }

        static func canHaveCopy(_ file: File) -> Bool {
            file.length >= smallestCopy && file.size > 0 && !(file.path as NSString).lastPathComponent.hasPrefix(".")
        }

        static func folder(_ name: String, _ parts: [Node], smallest: Int64) -> Node {
            let total = parts.reduce(0) { $0 + $1.size }
            var big = parts.filter { $0.size >= smallest && $0.kind != .rest }.sorted { ($0.size, $1.name) > ($1.size, $0.name) }
            let rest = total - big.reduce(0) { $0 + $1.size }
            if !big.isEmpty, rest > 0 { big.append(Node(name: "", size: rest, kind: .rest)) }
            return Node(name: name, size: total, kind: .folder, children: big)
        }

        /// The real folders and files directly inside. Links are skipped.
        static func children(_ path: String, _ shared: Shared) -> (folders: [String], files: [File]) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { shared.block(path); return ([], []) }
            var folders: [String] = [], files: [File] = []
            for name in names {
                var s = stat()
                guard lstat(path + "/" + name, &s) == 0 else { continue }
                switch s.st_mode & S_IFMT {
                case S_IFDIR: folders.append(name)
                case S_IFREG: files.append(file(path + "/" + name, s))
                default: break
                }
            }
            return (folders, files)
        }

        static func file(_ path: String, _ s: stat) -> File {
            File(path: path, size: Int64(s.st_blocks) * 512, length: Int64(s.st_size),
                 changed: Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec)))
        }

        static func run(_ path: String, isPrivate startsPrivate: Bool, smallest: Int64, _ shared: Shared) -> Result {
            struct Open { let name: String; let isPrivate: Bool; let isBundle: Bool; var parts: [Node] = []; var small: Int64 = 0 }
            var stack: [Open] = []
            var biggest: [File] = [], candidates: [File] = [], files = 0, told = 0
            var done = Node(name: (path as NSString).lastPathComponent, size: 0, kind: .folder)

            guard let start = strdup(path) else { return Result(node: done, biggest: [], candidates: [], files: 0) }
            defer { free(start) }
            var paths: [UnsafeMutablePointer<CChar>?] = [start, nil]
            // Stays on this disk, doesn't follow links and doesn't change the current folder.
            guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { shared.block(path); return Result(node: done, biggest: [], candidates: [], files: 0) }
            defer { fts_close(walk) }

            while let entry = fts_read(walk) {
                let e = entry.pointee
                switch Int32(e.fts_info) {
                case FTS_D:
                    // Opening a folder that is only in the cloud would download its list. Its "leaving" step still comes.
                    if let s = e.fts_statp, s.pointee.st_flags & dataless != 0 { fts_set(walk, entry, FTS_SKIP) }
                    let name = String(cString: e.fts_path + Int(e.fts_pathlen) - Int(e.fts_namelen))
                    let title = stack.isEmpty ? done.name : name
                    stack.append(Open(name: title, isPrivate: stack.last?.isPrivate ?? startsPrivate || isPrivate(title) || isCode(String(cString: e.fts_path)),
                                      isBundle: stack.last?.isBundle ?? false || bundles.contains((title as NSString).pathExtension.lowercased())))
                case FTS_DP:
                    guard let last = stack.popLast() else { continue }
                    var node = folder(last.name, last.parts, smallest: smallest)
                    let total = node.size + last.small
                    var children = node.children.filter { $0.kind != .rest }
                    let rest = total - children.reduce(0) { $0 + $1.size }
                    if !children.isEmpty, rest > 0 { children.append(Node(name: "", size: rest, kind: .rest)) }
                    node = Node(name: last.name, size: total, kind: .folder, children: last.isBundle ? [] : children)
                    if stack.isEmpty { done = node }
                    else if node.size >= smallest { stack[stack.count - 1].parts.append(node) }
                    else { stack[stack.count - 1].small += node.size }
                case FTS_F:
                    guard let s = e.fts_statp?.pointee, !stack.isEmpty else { continue }
                    files += 1
                    if files - told >= 5000 {
                        shared.add(files - told); told = files
                        if shared.isStopped() { return Result(node: done, biggest: [], candidates: [], files: files) }
                    }
                    let size = Int64(s.st_blocks) * 512
                    if s.st_nlink > 1, !shared.isFirst(s.st_ino) { continue }
                    let isOwn = !stack[stack.count - 1].isPrivate && Int64(s.st_size) >= smallestCopy
                    if size < smallest, !isOwn { stack[stack.count - 1].small += size; continue }
                    let found = file(String(cString: e.fts_path), s)
                    if size >= smallest {
                        stack[stack.count - 1].parts.append(Node(name: (found.path as NSString).lastPathComponent, size: size, kind: .file))
                        biggest.append(found)
                    } else { stack[stack.count - 1].small += size }
                    if isOwn, s.st_flags & dataless == 0, canHaveCopy(found) { candidates.append(found) }
                case FTS_DNR, FTS_ERR:
                    shared.block(String(cString: e.fts_path))
                    // A folder that can't be read has no "leaving" step.
                    if Int32(e.fts_info) == FTS_DNR, stack.count > Int(e.fts_level) { _ = stack.popLast() }
                default: break
                }
            }
            shared.add(files - told)
            if biggest.count > kept { biggest = Array(biggest.sorted { $0.size > $1.size }.prefix(kept)) }
            return Result(node: done, biggest: biggest, candidates: candidates, files: files)
        }
    }
}

/// Places boxes whose areas match their sizes, as close to squares as possible (Bruls, Huizing and van Wijk).
public enum Treemap {
    /// `sizes` must be sorted, biggest first. Returns one box for each.
    public static func layout(_ sizes: [Int64], in area: CGRect) -> [CGRect] {
        let total = Double(sizes.reduce(0, +))
        guard total > 0, area.width > 0, area.height > 0 else { return sizes.map { _ in .zero } }
        let scale = Double(area.width * area.height) / total
        let areas = sizes.map { Double(max($0, 0)) * scale }
        var boxes: [CGRect] = [], rest = area, i = 0

        func worst(_ row: ArraySlice<Double>, _ sum: Double, _ side: Double) -> Double {
            guard let most = row.first, let least = row.last, sum > 0, least > 0 else { return .infinity }
            return max(side * side * most / (sum * sum), sum * sum / (side * side * least))
        }
        while i < areas.count {
            let side = Double(min(rest.width, rest.height))
            guard side > 0, areas[i] > 0 else { boxes += areas[i...].map { _ in .zero }; break }
            var end = i + 1, sum = areas[i]
            while end < areas.count, worst(areas[i...end], sum + areas[end], side) <= worst(areas[i..<end], sum, side) { sum += areas[end]; end += 1 }
            let thick = sum / side
            var offset = 0.0
            for a in areas[i..<end] {
                let long = a / thick
                boxes.append(rest.width >= rest.height
                    ? CGRect(x: rest.minX, y: rest.minY + offset, width: thick, height: long)
                    : CGRect(x: rest.minX + offset, y: rest.minY, width: long, height: thick))
                offset += long
            }
            rest = rest.width >= rest.height
                ? CGRect(x: rest.minX + thick, y: rest.minY, width: max(0, rest.width - thick), height: rest.height)
                : CGRect(x: rest.minX, y: rest.minY + thick, width: rest.width, height: max(0, rest.height - thick))
            i = end
        }
        return boxes
    }
}
