import Foundation

/// The kinds of developer junk Joy knows about. Nothing outside this list is ever touched.
public enum Junk: String, Codable, CaseIterable, Identifiable, Sendable {
    case xcode, gradle, docker, packages
    case nodeModules, simulators, emulators, archives, claude, codex, cursor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .xcode: "Xcode build files"
        case .gradle: "Gradle cache"
        case .docker: "Docker build cache"
        case .packages: "Package downloads"
        case .nodeModules: "node_modules"
        case .simulators: "iOS simulators"
        case .emulators: "Android emulators"
        case .archives: "Xcode archives"
        case .claude: "Claude files"
        case .codex: "Codex files"
        case .cursor: "Cursor files"
        }
    }

    public var explanation: String {
        switch self {
        case .xcode: "Rebuilt on the next build"
        case .gradle: "Next Android build will be slower"
        case .docker: "Containers and databases stay"
        case .packages: "npm, Go, Swift, Homebrew…"
        case .nodeModules: "By project, oldest first"
        case .simulators, .emulators: "Apps inside them are deleted too"
        case .archives: "Old builds of your released apps"
        case .claude: "Never your chats or settings"
        case .codex: "Images and tools, never your chats"
        case .cursor: "Never your chats or settings"
        }
    }

    /// Green items can be recreated. The others need the user to choose exact items first.
    public var isSafe: Bool {
        switch self {
        case .xcode, .gradle, .docker, .packages: true
        case .nodeModules, .simulators, .emulators, .archives, .claude, .codex, .cursor: false
        }
    }

    /// The folders this junk lives in. Docker is asked directly, and node_modules are searched for.
    public func folders(home: URL) -> [URL] {
        let paths: [String] = switch self {
        case .xcode: ["Library/Developer/Xcode/DerivedData"]
        case .gradle: [".gradle/caches"]
        case .docker, .nodeModules: []
        case .packages: [
            ".npm/_cacache", "Library/Caches/Yarn", "Library/Caches/pnpm", "Library/Caches/go-build",
            "Library/Caches/org.swift.swiftpm", "Library/Caches/Homebrew", "Library/Caches/CocoaPods",
            "Library/Caches/pip", "Library/Caches/composer",
        ]
        case .simulators: ["Library/Developer/CoreSimulator/Devices"]
        case .emulators: [".android/avd"]
        case .archives: ["Library/Developer/Xcode/Archives"]
        case .claude: ["Library/Application Support/Claude/vm_bundles", ".local/share/claude/versions"]
        case .codex: [".codex/generated_images", ".cache/codex-runtimes"]
        case .cursor: [
            "Cache", "CachedData", "CachedExtensionVSIXs", "CachedProfilesData", "Code Cache", "GPUCache",
            "DawnGraphiteCache", "DawnWebGPUCache", "logs", "snapshots",
        ].map { "Library/Application Support/Cursor/" + $0 }
        }
        return paths.map { home.appending(path: $0) }
    }
}
