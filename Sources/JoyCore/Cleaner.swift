import Foundation

public enum CleanError: LocalizedError, Equatable {
    case notSafe
    case busy(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notSafe: "This item needs you to choose what to delete"
        case .busy(let app): "Close \(app) first, then try again"
        case .failed(let reason): reason
        }
    }
}

public enum Cleaner {
    public static func clean(_ junk: Junk, home: URL = URL(fileURLWithPath: NSHomeDirectory()),
                             isRunning: (String) -> Bool = Shell.isRunning) throws {
        guard junk.isSafe else { throw CleanError.notSafe }
        switch junk {
        case .xcode where isRunning("Xcode.app/Contents/MacOS/Xcode$"): throw CleanError.busy("Xcode")
        case .xcode where isRunning("xcodebuild"): throw CleanError.busy("the running Xcode build")
        case .gradle where isRunning("GradleDaemon|GradleWrapperMain"):
            throw CleanError.busy("Android Studio or the Gradle build")
        case .packages where isRunning("(npm|pnpm|yarn|brew|pip3?|pod|composer)[^ ]* (install|i|add|ci|update|upgrade)( |$)|go build|swift-build"):
            throw CleanError.busy("the running install or build")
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
        guard type == .typeDirectory else { throw CleanError.failed("The folder is a link, so Joy left it alone") }
        var failed = 0
        for name in try fm.contentsOfDirectory(atPath: folder.path) {
            do { try fm.removeItem(at: folder.appending(path: name)) } catch { failed += 1 }
        }
        if failed > 0 { throw CleanError.failed("\(failed) items couldn't be deleted") }
    }
}
