import Foundation

/// Finds projects with node_modules or Rust build folders in the home folder.
struct Project {
    enum Kind {
        case node, rust
        var folder: String { self == .node ? "node_modules" : "target" }
        /// Without this file next to it, the folder couldn't be made again.
        var recipe: String { self == .node ? "package.json" : "Cargo.toml" }
    }

    let folder: URL
    /// A monorepo can have several.
    var folders: [URL]

    /// Not searched: macOS would ask for permission for each of these, and Library isn't for projects.
    private static let skipped: Set<String> = [
        "Library", "Applications", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public",
    ]
    /// Downloaded or built files, never the user's own projects. Skipping them makes the search much faster.
    private static let generated: Set<String> = ["vendor", "Pods", "build", "dist", "target", "DerivedData"]
    private static let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]

    static func find(_ kind: Kind, home: URL) -> [Project] {
        let fm = FileManager.default
        // Most Macs don't have Rust: don't search them a second time.
        if kind == .rust, !fm.fileExists(atPath: home.appending(path: ".cargo").path) { return [] }
        var projects: [String: Project] = [:]
        let goModules = home.appending(path: "go/pkg").path
        let tops = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: options)) ?? []
        for top in tops where top.hasDirectoryPath && !skipped.contains(top.lastPathComponent) {
            guard let walk = fm.enumerator(at: top, includingPropertiesForKeys: [.isDirectoryKey], options: options,
                                           errorHandler: { _, _ in true }) else { continue }
            while let url = walk.nextObject() as? URL {
                // Links to folders have no trailing slash, so they are never followed or offered.
                guard url.hasDirectoryPath else { continue }
                if walk.level > 10 || url.lastPathComponent == "node_modules" || generated.contains(url.lastPathComponent) || url.path == goModules { walk.skipDescendants() }
                guard url.lastPathComponent == kind.folder else { continue }
                let parent = url.deletingLastPathComponent()
                guard fm.fileExists(atPath: parent.appending(path: kind.recipe).path) else { continue }
                // Cargo marks its own build folders. Another folder with this name could be anything.
                if kind == .rust, !fm.fileExists(atPath: url.appending(path: "CACHEDIR.TAG").path) { continue }
                let folder = repository(of: parent, upTo: top) ?? parent
                projects[folder.path, default: Project(folder: folder, folders: [])].folders.append(url)
            }
        }
        return Array(projects.values)
    }

    /// The nearest folder with .git, so a monorepo is one project.
    private static func repository(of folder: URL, upTo top: URL) -> URL? {
        var current = folder
        while current.path.hasPrefix(top.path) {
            if FileManager.default.fileExists(atPath: current.appending(path: ".git").path) { return current }
            current.deleteLastPathComponent()
        }
        return nil
    }

    /// "707/frontend" instead of just "frontend", which many projects have.
    var name: String {
        let name = folder.lastPathComponent
        let common = ["frontend", "backend", "web", "app", "client", "server", "api", "admin", "landing"]
        return common.contains(name.lowercased()) ? folder.deletingLastPathComponent().lastPathComponent + "/" + name : name
    }

    /// The newest change to the project's own files, or its last commit.
    var lastWorked: Date {
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        var newest = date(folder.appending(path: ".git/logs/HEAD"))
        let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                                                  options: Self.options, errorHandler: { _, _ in true })
        while let url = walk?.nextObject() as? URL {
            if url.hasDirectoryPath {
                if ["node_modules", "target"].contains(url.lastPathComponent) { walk?.skipDescendants() }
            } else {
                newest = max(newest, date(url))
            }
        }
        return newest
    }

    /// pnpm shares files between projects, so deleting one copy frees less than its size.
    var usesPnpm: Bool {
        folders.contains { FileManager.default.fileExists(atPath: $0.appending(path: ".pnpm").path) }
    }
}
