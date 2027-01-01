import Foundation

/// The kinds of developer junk Joy cleans from its panel. The panel never touches anything outside this list.
public enum Junk: String, Codable, CaseIterable, Identifiable, Sendable {
    case xcode, gradle, docker, packages
    case nodeModules, rust, simulators, simulatorSystems, deviceSupport, emulators, archives, jetbrains, claude, codex, cursor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .xcode: String(localized: "Xcode build files")
        case .gradle: String(localized: "Gradle cache")
        case .docker: String(localized: "Docker build cache")
        case .packages: String(localized: "Package downloads")
        case .nodeModules: "node_modules"
        case .rust: String(localized: "Rust build files")
        case .simulators: String(localized: "iOS simulators")
        case .simulatorSystems: String(localized: "iOS simulator systems")
        case .deviceSupport: String(localized: "Xcode device files")
        case .emulators: String(localized: "Android emulators")
        case .archives: String(localized: "Xcode archives")
        case .jetbrains: String(localized: "JetBrains and Android Studio")
        case .claude: String(localized: "Claude files")
        case .codex: String(localized: "Codex files")
        case .cursor: String(localized: "Cursor files")
        }
    }

    public var explanation: String {
        switch self {
        case .xcode: String(localized: "Rebuilt on the next build")
        case .gradle: String(localized: "Next Android build will be slower")
        case .docker: String(localized: "Containers and databases stay")
        case .packages: String(localized: "npm, Go, Rust, Swift, Homebrew…")
        case .nodeModules, .rust: String(localized: "By project, oldest first")
        case .simulators, .emulators: String(localized: "Apps inside them are deleted too")
        case .simulatorSystems: String(localized: "Old iOS versions for testing")
        case .deviceSupport: String(localized: "For iPhones you connected before")
        case .archives: String(localized: "Old builds of your released apps")
        case .jetbrains: String(localized: "Search indexes. Local History stays")
        case .claude: String(localized: "Never your chats or settings")
        case .codex: String(localized: "Images and tools, never your chats")
        case .cursor: String(localized: "Never your chats or settings")
        }
    }

    /// What you will notice after it's gone.
    public var after: String {
        switch self {
        case .xcode: String(localized: "The next build of each project takes longer once.")
        case .gradle: String(localized: "Gradle downloads its files again. The next Android build takes longer and needs internet.")
        case .docker: String(localized: "The next docker build takes longer. Images, containers and volumes stay.")
        case .packages: String(localized: "The next install downloads packages again and needs internet.")
        case .nodeModules: String(localized: "Run npm install (or pnpm, yarn) in the project before you use it again.")
        case .rust: String(localized: "The next cargo build of the project starts from zero.")
        case .simulators: String(localized: "Apps and test data inside are gone. You can add a new simulator in Xcode.")
        case .simulatorSystems: String(localized: "Simulators with this version stop working until you download it again in Xcode, about 8 GB.")
        case .deviceSupport: String(localized: "Xcode copies them again when you connect an iPhone with that version. It takes a few minutes.")
        case .emulators: String(localized: "Apps and test data inside are gone. You can make a new emulator in Android Studio.")
        case .archives: String(localized: "You can't read crash reports of these versions any more, unless you saved the dSYM files.")
        case .jetbrains: String(localized: "The next start is slower, because the app reads your projects again.")
        case .claude: String(localized: "The Claude app downloads its virtual machine again when it needs it.")
        case .codex: String(localized: "Deleted images don't come back. Codex downloads its tools again.")
        case .cursor: String(localized: "Cursor makes its caches again. Snapshots don't come back.")
        }
    }

    /// Green items can be recreated. The others need the user to choose exact items first.
    public var isSafe: Bool {
        switch self {
        case .xcode, .gradle, .docker, .packages: true
        default: false
        }
    }

    /// Apple's own tool deletes these right away. Everything else you choose goes to the Trash.
    public var usesTrash: Bool { self != .simulators && self != .simulatorSystems }

    /// The folders this junk lives in. Docker and simulator systems are asked directly, and projects are searched for.
    public func folders(home: URL) -> [URL] {
        if self == .jetbrains { return JetBrains.products(home: home).flatMap(\.folders) }
        let paths: [String] = switch self {
        case .xcode: ["Library/Developer/Xcode/DerivedData"]
        case .gradle: [".gradle/caches"]
        case .docker, .nodeModules, .rust, .simulatorSystems, .jetbrains: []
        case .packages: [
            ".npm/_cacache", "Library/Caches/Yarn", "Library/Caches/pnpm", "Library/Caches/go-build",
            "Library/Caches/org.swift.swiftpm", "Library/Caches/Homebrew", "Library/Caches/CocoaPods",
            "Library/Caches/pip", "Library/Caches/composer", ".cargo/registry/cache", ".cargo/registry/src",
            ".cargo/git/db", ".cargo/git/checkouts", ".bun/install/cache", ".cache/uv",
            "Library/Caches/deno/npm", "Library/Caches/deno/remote", "Library/Caches/deno/gen",
        ]
        case .simulators: ["Library/Developer/CoreSimulator/Devices"]
        case .deviceSupport: ["iOS", "watchOS", "tvOS", "visionOS"].map { "Library/Developer/Xcode/\($0) DeviceSupport" }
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
