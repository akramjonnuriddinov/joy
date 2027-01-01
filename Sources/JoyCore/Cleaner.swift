import Foundation

public enum CleanError: LocalizedError, Equatable {
    case notSafe
    case busy(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notSafe: String(localized: "This item needs you to choose what to delete")
        case .busy(let app): String(localized: "Close \(app) first, then try again")
        case .failed(let reason): reason
        }
    }
}

/// One folder or file that a click on Clean would delete.
public struct Piece: Identifiable, Equatable, Sendable {
    public let url: URL
    public let size: Int64
    public var id: String { url.path }
}

public enum Cleaner {
    /// Exactly what `clean` would delete, biggest first. Empty for Docker, which only knows its own total.
    public static func preview(_ junk: Junk, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [Piece] {
        guard junk.isSafe else { return [] }
        let fm = FileManager.default
        let folders = junk.folders(home: home).filter { (try? fm.attributesOfItem(atPath: $0.path)[.type]) as? FileAttributeType == .typeDirectory }
        // One cache folder: show what is in it. Several: show the folders themselves.
        let urls = junk.folders(home: home).count > 1 ? folders
            : folders.flatMap { folder in ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appending(path: $0) } }
        return parallel(urls) { Piece(url: $0, size: Disk.size(of: $0)) }.filter { $0.size > 0 }.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
    }

    /// Does slow file work for several items at once.
    static func parallel<T, R>(_ items: [T], _ work: (T) -> R) -> [R] {
        var results = [R?](repeating: nil, count: items.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: items.count) { i in
            let result = work(items[i])
            lock.withLock { results[i] = result }
        }
        return results.map { $0! }
    }

    public static func clean(_ junk: Junk, home: URL = URL(fileURLWithPath: NSHomeDirectory()),
                             isRunning: (String) -> Bool = Shell.isRunning) throws {
        guard junk.isSafe else { throw CleanError.notSafe }
        switch junk {
        case .xcode where isRunning("Xcode.app/Contents/MacOS/Xcode$"): throw CleanError.busy("Xcode")
        case .xcode where isRunning("xcodebuild"): throw CleanError.busy(String(localized: "the running Xcode build"))
        case .gradle where isRunning("GradleDaemon|GradleWrapperMain"):
            throw CleanError.busy(String(localized: "Android Studio or the Gradle build"))
        case .packages where isRunning("(npm|pnpm|yarn|bun|uv|deno|brew|pip3?|pod|composer)[^ ]* (install|i|add|ci|update|upgrade|sync)( |$)|go build|swift-build|bin/rustc|bin/cargo "):
            throw CleanError.busy(String(localized: "the running install or build"))
        default: break
        }
        if junk == .docker { return try Docker.pruneBuildCache() }
        var problem: Error?
        for folder in junk.folders(home: home) {
            do { try empty(folder) } catch { problem = error } // still clean the others
        }
        if let problem { throw problem }
    }

    /// Deletes what is inside the folder and keeps the folder itself.
    static func empty(_ folder: URL) throws {
        let fm = FileManager.default
        // If someone replaced the folder with a link, its files live somewhere else: leave them alone.
        guard let type = try? fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType else { return }
        guard type == .typeDirectory else { throw CleanError.failed(String(localized: "The folder is a link, so Joy left it alone")) }
        var failed = 0
        for name in try fm.contentsOfDirectory(atPath: folder.path) {
            do { try fm.removeItem(at: folder.appending(path: name)) } catch { failed += 1 }
        }
        if failed > 0 { throw CleanError.failed(String(localized: "Items that couldn't be deleted: \(failed)")) }
    }
}
