import Foundation

/// Explains the hidden folders that macOS mostly reports as "System Data". It only reads sizes and never deletes.
/// What Joy's other rows already cover is left out, so nothing is counted twice.
public enum SystemData {
    public struct Part: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        /// What it is and how to make it smaller, in plain words.
        public let advice: String
        public let size: Int64
        /// The folder to show in Finder, if there is one.
        public let folder: URL?
    }

    /// Each source is measured on its own, so the first results show up while slower ones still run.
    public enum Source: CaseIterable, Sendable {
        case appData, caches, hidden, library, system, purgeable
        /// Last, because macOS may first ask the user to let Joy see other apps' data.
        case containers, groupContainers
    }

    /// Smaller parts would only make the list long.
    public static let smallest: Int64 = 300_000_000

    public static func parts(_ source: Source, home: URL = URL(fileURLWithPath: NSHomeDirectory()),
                             smallest: Int64 = smallest) -> [Part] {
        let library = home.appending(path: "Library")
        switch source {
        case .appData: return measure(children(of: library.appending(path: "Application Support")), source, home, smallest)
        case .caches: return measure(children(of: library.appending(path: "Caches")), source, home, smallest)
        case .containers: return measure(children(of: library.appending(path: "Containers")), source, home, smallest)
        case .groupContainers: return measure(children(of: library.appending(path: "Group Containers")), source, home, smallest)
        case .hidden: return measure(children(of: home).filter { $0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != ".Trash" }, source, home, smallest)
        case .library: return measure(["Android", "Developer/Xcode", "pnpm", "Logs"].map { library.appending(path: $0) }, source, home, smallest)
        case .system: return measure(["/private/var/vm", "/private/var/folders", "/opt/homebrew"].map { URL(fileURLWithPath: $0) }, source, home, smallest)
        case .purgeable:
            let size = Disk.purgeable()
            return size < smallest ? [] : [Part(id: "purgeable", title: String(localized: "Space macOS frees by itself"),
                advice: String(localized: "Time Machine copies, iCloud files and caches. macOS removes them when it needs room."), size: size, folder: nil)]
        }
    }

    private static func children(of folder: URL) -> [URL] {
        // Only real folders: a link's contents belong to another place.
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            // The list can spell the same place differently (/var, /private/var), and covered folders are matched by path.
            .map { folder.appending(path: $0.lastPathComponent) }
    }

    private static func measure(_ folders: [URL], _ source: Source, _ home: URL, _ smallest: Int64) -> [Part] {
        let folders = folders.filter { FileManager.default.fileExists(atPath: $0.path) }
        let covered = Junk.allCases.flatMap { $0.folders(home: home) }.map(\.path)
            .filter { path in folders.contains { path == $0.path || path.hasPrefix($0.path + "/") } }
        let sizes = sizes(folders.map(\.path)), coveredSizes = sizes.isEmpty ? [:] : Self.sizes(covered)
        return folders.compactMap { folder in
            guard var size = sizes[folder.path] else { return nil }
            for (path, inside) in coveredSizes where path == folder.path || path.hasPrefix(folder.path + "/") { size -= inside }
            guard size >= smallest else { return nil }
            let (title, advice) = describe(folder.lastPathComponent, source)
            return Part(id: folder.path, title: title, advice: advice, size: size, folder: folder)
        }
    }

    /// `du` is much faster than walking the files here. It stays on this disk and doesn't follow links.
    static func sizes(_ paths: [String]) -> [String: Int64] {
        let paths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !paths.isEmpty, let r = Shell.run("/usr/bin/du", ["-xsk"] + paths, timeout: 120) else { return [:] }
        return parse(r.output)
    }

    static func parse(_ du: String) -> [String: Int64] {
        var sizes: [String: Int64] = [:]
        for line in du.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            if parts.count == 2, let kilobytes = Int64(parts[0].trimmingCharacters(in: .whitespaces)) { sizes[String(parts[1])] = kilobytes * 1024 }
        }
        return sizes
    }

    // MARK: Plain words

    static func describe(_ name: String, _ source: Source) -> (title: String, advice: String) {
        switch (source, name) {
        case (.containers, "com.docker.docker"):
            return (String(localized: "Docker"), String(localized: "Images, containers and databases. Remove unused ones in Docker Desktop."))
        case (.system, "vm"): return (String(localized: "Memory saved on disk"), String(localized: "macOS uses this when memory is full. A restart makes it smaller."))
        case (.system, "folders"): return (String(localized: "Temporary files"), String(localized: "macOS removes old ones. A restart helps."))
        case (.system, "homebrew"): return (String(localized: "Homebrew programs"), String(localized: "See them with “brew list”, remove one with “brew uninstall”."))
        case (.library, "Android"): return (String(localized: "Android SDK"), String(localized: "Remove old versions in Android Studio > SDK Manager."))
        case (.library, "Xcode"): return (String(localized: "Xcode device files"), String(localized: "Support files for iPhones you connected. Xcode makes them again."))
        case (.library, "pnpm"): return (String(localized: "pnpm store"), String(localized: "Shared by your projects. “pnpm store prune” removes unused packages."))
        case (.library, _): return (String(localized: "Logs"), String(localized: "Old reports from apps."))
        case (.hidden, ".ollama"): return (String(localized: "Ollama models"), String(localized: "AI models. See them with “ollama list”, remove one with “ollama rm”."))
        case (.hidden, ".lmstudio"): return (String(localized: "LM Studio models"), String(localized: "AI models. Remove them in LM Studio."))
        case (.hidden, ".codex"): return (String(localized: "Codex data"), String(localized: "Your chats and settings are here. Don't delete the folder."))
        case (.hidden, ".claude"): return (String(localized: "Claude Code data"), String(localized: "Your chats and settings are here. Don't delete the folder."))
        case (.hidden, ".cache"): return (String(localized: "Command-line caches"), String(localized: "Tools and AI models keep downloads here."))
        case (.hidden, ".gradle"): return (String(localized: "Gradle tools"), String(localized: "Gradle downloads what it needs again."))
        case (.hidden, ".android"): return (String(localized: "Android settings"), String(localized: "Emulators are listed above."))
        case (.hidden, ".colima"), (.hidden, ".lima"): return (String(localized: "Colima"), String(localized: "Its virtual machine, with your containers. “colima delete” removes everything in it."))
        case (.hidden, ".local"): return (String(localized: "Command-line programs"), String(localized: "Podman keeps its virtual machine here too: “podman system prune” removes what you don't use."))
        case (.hidden, ".bun"): return (String(localized: "Bun"), String(localized: "Bun and the programs you installed with it."))
        case (.hidden, ".vscode"): return (String(localized: "VS Code extensions"), String(localized: "Remove the ones you don't use in VS Code."))
        case (.hidden, ".rustup"), (.hidden, ".cargo"): return (String(localized: "Rust (\(name))"), String(localized: "Rust versions and packages. See them with “rustup toolchain list”."))
        case (.hidden, ".nvm"): return (String(localized: "Node versions"), String(localized: "See them with “nvm ls”, remove one with “nvm uninstall”."))
        case (.hidden, ".pub-cache"): return (String(localized: "Flutter packages"), String(localized: "Projects download them again with “flutter pub get”."))
        case (.hidden, ".dartServer"): return (String(localized: "Dart analysis cache"), String(localized: "Your code editor makes it again."))
        case (.hidden, _): return (name, String(localized: "Settings and files of a command-line tool. Check before you delete."))
        case (.appData, "com.docker.install"): return (String(localized: "Docker update"), String(localized: "Downloaded by Docker. Open Docker to finish the update."))
        case (.appData, "com.apple.wallpaper"): return (String(localized: "Moving wallpapers"), String(localized: "Downloaded in System Settings > Wallpaper."))
        case (.appData, "Code"): return (String(localized: "VS Code"), String(localized: "Its settings and caches. Don't delete the folder."))
        case (.appData, "Google"): return (String(localized: "Chrome and Google apps"), String(localized: "Your browser profiles are here. Clear browsing data in Chrome."))
        case (.caches, "ms-playwright"): return (String(localized: "Playwright browsers"), String(localized: "“npx playwright install” downloads them again."))
        case (_, _) where name.hasPrefix("com.apple."): return ("macOS: " + appName(name), String(localized: "Part of macOS. Leave it alone."))
        case (.caches, _): return (String(localized: "\(appName(name)) cache"), String(localized: "The app makes it again. Quit the app before you delete it."))
        case (.groupContainers, _) where name.localizedCaseInsensitiveContains("telegram"),
             (.containers, _) where name.localizedCaseInsensitiveContains("telegram"),
             (.appData, _) where name.localizedCaseInsensitiveContains("telegram"):
            return (String(localized: "Telegram"), String(localized: "Clear it in Telegram > Settings > Data and Storage."))
        default: return (appName(name), String(localized: "This app's data. Clear it in the app, or remove the app if you don't use it."))
        }
    }

    /// "6N38VWS5BX.com.company.Some-App" becomes "Some App". Names that are already readable stay.
    static func appName(_ folder: String) -> String {
        let parts = folder.split(separator: ".")
        guard parts.count > 2, let last = parts.last else { return folder.prefix(1).uppercased() + folder.dropFirst() }
        let generic = ["shared", "desktop", "app", "mac", "macos", "group", "client", "install"]
        let word = generic.contains(last.lowercased()) ? parts[parts.count - 2] : last
        return word.replacing("-", with: " ").prefix(1).uppercased() + word.replacing("-", with: " ").dropFirst()
    }
}
