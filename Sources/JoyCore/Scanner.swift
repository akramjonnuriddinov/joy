import Foundation

public enum Measurement: Equatable, Sendable {
    case size(Int64)
    case unavailable(String)
    /// This Mac doesn't have the tool, so there's no reason to show it.
    case missing
}

public enum Scanner {
    public static func measure(_ junk: Junk, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Measurement {
        let exists = junk.folders(home: home).contains { FileManager.default.fileExists(atPath: $0.path) }
        switch junk {
        case .docker: return Docker.buildCacheSize()
        case .simulatorSystems:
            // Without Xcode, xcrun would open an "install developer tools" window.
            guard FileManager.default.fileExists(atPath: "/Library/Developer/CoreSimulator"), home.path == NSHomeDirectory(),
                  let list = try? Choices.list(junk, home: home), !list.isEmpty else { return .missing }
            return .size(list.filter { $0.locked != Choices.newestSystem }.reduce(0) { $0 + $1.size })
        case .nodeModules, .rust:
            let list = (try? Choices.list(junk, home: home)) ?? []
            return list.isEmpty ? .missing : .size(list.reduce(0) { $0 + $1.size })
        case _ where !exists: return .missing
        case .claude:
            // Part of this folder is the version in use, so count only what can be removed.
            let list = (try? Choices.list(junk, home: home)) ?? []
            return .size(list.filter { $0.locked != Choices.currentVersion }.reduce(0) { $0 + $1.size })
        default: return .size(junk.folders(home: home).reduce(0) { $0 + Disk.size(of: $1) })
        }
    }
}
