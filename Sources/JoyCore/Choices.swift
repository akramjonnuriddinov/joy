import Foundation

/// One thing the user can tick: a simulator, an emulator, an archive…
public struct Choice: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let size: Int64
    public var preview: URL?
    /// Why it can't be chosen right now.
    public var locked: String?
    /// Exactly what goes to the Trash. Empty for things Apple's own tool deletes.
    public var paths: [URL] = []
}

/// Something Joy moved to the Trash, and where it was before.
public struct Trashed: Codable, Equatable, Sendable {
    public let from: URL
    public let to: URL
}

public enum Choices {
    static var currentVersion: String { String(localized: "Current version") }
    static var newestSystem: String { String(localized: "Newest: Xcode needs it") }
    static var runningNow: String { String(localized: "Running now") }

    public static func toTrash(_ url: URL) throws -> URL? {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        return place as URL?
    }

    public static func list(_ junk: Junk, home: URL = URL(fileURLWithPath: NSHomeDirectory())) throws -> [Choice] {
        if junk == .simulators { return try simulators() }
        if junk == .simulatorSystems { return try simulatorSystems() }
        return files(junk, home: home, isUsed: Processes.isUsing, size: Disk.size).map { item in
            var choice = item.choice
            choice.paths = item.urls
            return choice
        }
    }

    /// Simulators are deleted by Apple's own tool. Everything else goes to the Trash.
    /// Each trashed item is reported right away, so it can be put back even when a later one fails.
    public static func delete(_ ids: Set<String>, of junk: Junk,
                              home: URL = URL(fileURLWithPath: NSHomeDirectory()),
                              isUsed: (String) -> Bool = Processes.isUsing,
                              trash: (URL) throws -> URL? = toTrash, trashed: (Trashed) -> Void = { _ in }) throws {
        var failed = 0
        if !junk.usesTrash {
            // Look again: a simulator may have been opened since the list was made.
            let open = Set(try list(junk, home: home).filter { $0.locked == nil }.map(\.id))
            let command = junk == .simulators ? ["simctl", "delete"] : ["simctl", "runtime", "delete"]
            for id in ids {
                let ok = UUID(uuidString: id) != nil && open.contains(id)
                    && Shell.run("/usr/bin/xcrun", command + [id], timeout: 300)?.status == 0
                if !ok { failed += 1 }
            }
        } else {
            // Look again, so an id can only ever mean something Joy listed itself and that isn't in use now.
            let items = files(junk, home: home, isUsed: isUsed, size: { _ in 0 })
            for id in ids {
                guard let item = items.first(where: { $0.choice.id == id }), item.choice.locked == nil else {
                    failed += 1
                    continue
                }
                do { for url in item.urls { if let place = try trash(url) { trashed(Trashed(from: url, to: place)) } } } catch { failed += 1 }
            }
        }
        if failed > 0 { throw CleanError.failed(String(localized: "Items that couldn't be deleted: \(failed)")) }
    }

    // MARK: Simulators

    private struct SimulatorList: Decodable {
        struct Device: Decodable {
            let udid: String
            let name: String
            let state: String
            let dataPath: String
        }
        let devices: [String: [Device]]
    }

    private static func simulators() throws -> [Choice] {
        guard let r = Shell.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"], timeout: 40), r.status == 0 else {
            throw CleanError.failed(String(localized: "Couldn't list simulators. Is Xcode installed?"))
        }
        return try parseSimulators(r.output) { Disk.size(of: URL(fileURLWithPath: $0).deletingLastPathComponent()) }
    }

    static func parseSimulators(_ json: String, size: (String) -> Int64) throws -> [Choice] {
        let list = try JSONDecoder().decode(SimulatorList.self, from: Data(json.utf8))
        return list.devices.flatMap { runtime, devices in
            devices.map { d in
                Choice(id: d.udid, title: d.name, detail: runtimeName(runtime), size: size(d.dataPath),
                       locked: d.state == "Shutdown" ? nil : runningNow)
            }
        }
        .sorted { ($0.size, $1.title) > ($1.size, $0.title) }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-5" becomes "iOS 26.5".
    static func runtimeName(_ id: String) -> String {
        let parts = (id.split(separator: ".").last ?? "").split(separator: "-")
        guard let system = parts.first else { return id }
        return "\(system) \(parts.dropFirst().joined(separator: "."))"
    }

    // MARK: Simulator systems

    private static func simulatorSystems() throws -> [Choice] {
        guard let r = Shell.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 40), r.status == 0,
              let devices = Shell.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"], timeout: 40), devices.status == 0 else {
            throw CleanError.failed(String(localized: "Couldn't list simulators. Is Xcode installed?"))
        }
        return try parseSimulatorSystems(r.output, devices: devices.output)
    }

    /// The newest version of each system stays locked, because Xcode needs one to build. So does one with a running simulator:
    /// Apple's tool would shut that simulator down.
    static func parseSimulatorSystems(_ json: String, devices: String) throws -> [Choice] {
        struct System: Decodable {
            let version: String?
            let sizeBytes: Int64?
            let runtimeIdentifier: String?
            let deletable: Bool?
            let lastUsedAt: String?
        }
        let systems = try JSONDecoder().decode([String: System].self, from: Data(json.utf8))
        let list = try JSONDecoder().decode(SimulatorList.self, from: Data(devices.utf8))
        let running = Set(list.devices.filter { $0.value.contains { $0.state != "Shutdown" } }.keys)
        func kind(_ s: System) -> String { runtimeName(s.runtimeIdentifier ?? "").split(separator: " ").first.map(String.init) ?? "iOS" }
        func isNewer(_ a: String, _ b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
        let newest = Dictionary(grouping: systems.values, by: kind).mapValues { $0.compactMap(\.version).max { isNewer($1, $0) } }
        return systems.map { id, s in
            let used = s.lastUsedAt.flatMap { try? Date($0, strategy: .iso8601) }?.formatted(date: .abbreviated, time: .omitted)
            let count = list.devices[s.runtimeIdentifier ?? ""]?.count ?? 0
            let locked = running.contains(s.runtimeIdentifier ?? "") ? runningNow
                : s.version == nil || s.version == newest[kind(s)] ?? nil ? newestSystem
                : s.deletable == false ? String(localized: "Part of Xcode") : nil
            return Choice(id: id, title: "\(kind(s)) \(s.version ?? "?")",
                          detail: (used.map { String(localized: "Last used \($0)") + ", " } ?? "") + String(localized: "simulators: \(count)"),
                          size: s.sizeBytes ?? 0, locked: locked)
        }
        .sorted { isNewer($1.title, $0.title) }
    }

    // MARK: Files and folders

    private struct Item {
        let choice: Choice
        let urls: [URL]
    }

    private static func files(_ junk: Junk, home: URL, isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        let roots = junk.folders(home: home)
        switch junk {
        case .nodeModules, .rust: return projects(junk == .rust ? .rust : .node, home: home, isUsed: isUsed, size: size)
        case .jetbrains: return jetbrains(home: home, isUsed: isUsed, size: size)
        case .deviceSupport: return deviceSupport(roots, isUsed: isUsed, size: size)
        case .codex: return codexTools(roots[1], isUsed: isUsed, size: size) + codexImages(roots[0], size: size)
        case .emulators: return emulators(roots[0], isUsed: isUsed, size: size)
        case .archives: return archives(roots[0], size: size)
        case .claude: return claude(vm: roots[0], versions: roots[1], home: home, isUsed: isUsed, size: size)
        case .cursor: return cursor(roots, isUsed: isUsed, size: size)
        default: return []
        }
    }

    /// Real folders and files directly inside `folder`. Links are skipped.
    private static func contents(_ folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true }
    }

    private static func date(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    private static func day(_ url: URL) -> String { date(url).formatted(date: .abbreviated, time: .omitted) }

    /// Oldest projects first, because those are the ones you probably don't need installed.
    private static func projects(_ kind: Project.Kind, home: URL, isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        let projects = Project.find(kind, home: home)
        let sizes = Cleaner.parallel(projects) { $0.folders.reduce(0) { $0 + size($1) } }
        let dates = Cleaner.parallel(projects, \.lastWorked)
        return projects.indices.sorted { dates[$0] < dates[$1] }.map { i in
            let project = projects[i]
            return Item(choice: Choice(
                id: project.folder.path, title: project.name,
                detail: dates[i].formatted(date: .abbreviated, time: .omitted) + (project.usesPnpm ? ", " + String(localized: "pnpm: frees less") : ""),
                size: sizes[i], locked: isUsed(project.folder.path + "/") ? runningNow : nil), urls: project.folders)
        }
    }

    private static func jetbrains(home: URL, isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        JetBrains.products(home: home).map { product in
            // "PhpStorm 2026.2" runs from "PhpStorm.app", "IntelliJIdea 2026.2" from "IntelliJ IDEA.app".
            let app = product.name.split(separator: " ").dropLast().joined(separator: " ")
            let names = app == "IntelliJIdea" || app == "IdeaIC" ? ["IntelliJ IDEA"] : app.hasPrefix("PyCharm") ? ["PyCharm"] : [app]
            let used = names.contains { isUsed("/\($0)") }
            return Item(choice: Choice(id: product.name, title: product.name, detail: String(localized: "Search indexes and downloads"),
                                       size: product.folders.reduce(0) { $0 + size($1) },
                                       locked: used ? String(localized: "Close \(app) first") : nil), urls: product.folders)
        }
    }

    /// One folder for each iPhone and system version that was connected.
    private static func deviceSupport(_ roots: [URL], isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        let used = isUsed("/Xcode.app/Contents/MacOS/Xcode")
        return roots.flatMap { root in
            contents(root).filter(\.hasDirectoryPath).map { folder in
                Item(choice: Choice(id: root.lastPathComponent + "/" + folder.lastPathComponent, title: folder.lastPathComponent,
                                    detail: String(localized: "Last changed \(day(folder))"), size: size(folder),
                                    locked: used ? String(localized: "Close \("Xcode") first") : nil), urls: [folder])
            }
        }
        .sorted { $0.choice.id.compare($1.choice.id, options: .numeric) == .orderedAscending }
    }

    /// Only folders Cursor makes again by itself, and its snapshots. Chats and settings are in "User", which Joy leaves alone.
    private static func cursor(_ roots: [URL], isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        let locked = isUsed("/Cursor.app/Contents/MacOS/") ? String(localized: "Close \("Cursor") first") : nil
        let real = roots.filter { !contents($0).isEmpty }
        let snapshots = real.filter { $0.lastPathComponent == "snapshots" }
        let caches = real.filter { $0.lastPathComponent != "snapshots" }
        return [("snapshots", String(localized: "Snapshots"), String(localized: "Older versions of your code"), snapshots),
                ("caches", String(localized: "Caches and logs"), String(localized: "Made again when needed"), caches)].compactMap { id, title, detail, urls in
            urls.isEmpty ? nil : Item(choice: Choice(id: id, title: title, detail: detail,
                                                     size: urls.reduce(0) { $0 + size($1) }, locked: locked), urls: urls)
        }
    }

    /// Extra programs the Codex app keeps in its cache folder.
    private static func codexTools(_ root: URL, isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        contents(root).filter(\.hasDirectoryPath).map { folder in
            let used = isUsed("/codex-runtimes/") || isUsed("/ChatGPT.app/Contents/MacOS/")
            return Item(choice: Choice(id: "tools/" + folder.lastPathComponent, title: String(localized: "Extra tools"),
                                       detail: String(localized: "Last changed \(day(folder))"), size: size(folder),
                                       locked: used ? String(localized: "Close \("ChatGPT") first") : nil), urls: [folder])
        }
    }

    private static func codexImages(_ root: URL, size: (URL) -> Int64) -> [Item] {
        contents(root).filter(\.hasDirectoryPath).map { folder -> (Date, Item) in
            let images = contents(folder).filter { ["png", "jpg", "jpeg", "webp"].contains($0.pathExtension.lowercased()) }
            let newest = images.max { date($0) < date($1) }
            let when = date(newest ?? folder)
            return (when, Item(choice: Choice(
                id: folder.lastPathComponent, title: when.formatted(date: .abbreviated, time: .shortened),
                detail: String(localized: "Images: \(images.count)"),
                size: size(folder), preview: newest), urls: [folder]))
        }
        .sorted { $0.0 > $1.0 }
        .map(\.1)
    }

    /// An emulator is a "Name.avd" folder and a "Name.ini" file next to it.
    private static func emulators(_ root: URL, isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        contents(root).filter { $0.pathExtension == "avd" && $0.hasDirectoryPath }.map { folder in
            let name = folder.deletingPathExtension().lastPathComponent
            let ini = root.appending(path: name + ".ini")
            let urls = FileManager.default.fileExists(atPath: ini.path) ? [folder, ini] : [folder]
            return Item(choice: Choice(id: name, title: name.replacingOccurrences(of: "_", with: " "),
                                       detail: String(localized: "Last used \(day(folder))"), size: size(folder),
                                       locked: isUsed("qemu-system") ? String(localized: "Close the emulator first") : nil), urls: urls)
        }
        .sorted { $0.choice.size > $1.choice.size }
    }

    /// Xcode keeps archives in one folder per day.
    private static func archives(_ root: URL, size: (URL) -> Int64) -> [Item] {
        contents(root).filter(\.hasDirectoryPath).flatMap { folder in
            contents(folder).filter { $0.pathExtension == "xcarchive" }.map { archive in
                let name = archive.deletingPathExtension().lastPathComponent
                let app = contents(archive.appending(path: "Products/Applications")).first { $0.pathExtension == "app" }
                let info = app.flatMap { NSDictionary(contentsOf: $0.appending(path: "Info.plist")) }
                let title = (info?["CFBundleDisplayName"] ?? info?["CFBundleName"]) as? String ?? name
                let version = (info?["CFBundleShortVersionString"] as? String).map { "\($0), " } ?? ""
                return Item(choice: Choice(id: folder.lastPathComponent + "/" + archive.lastPathComponent, title: title,
                                           detail: version + date(archive).formatted(date: .abbreviated, time: .shortened), size: size(archive)), urls: [archive])
            }
        }
        .sorted { $0.choice.id > $1.choice.id }
    }

    /// The desktop app's virtual machine and old Claude Code versions. Never ~/.claude, where chats and settings are.
    private static func claude(vm: URL, versions: URL, home: URL, isUsed: (String) -> Bool, size: (URL) -> Int64) -> [Item] {
        var items: [Item] = []
        if !contents(vm).isEmpty {
            let used = isUsed("/Claude.app/Contents/MacOS/Claude")
            items.append(Item(choice: Choice(id: "vm", title: String(localized: "Desktop app's virtual machine"),
                                             detail: String(localized: "Last changed \(day(vm))"), size: size(vm),
                                             locked: used ? String(localized: "Close \("Claude") first") : nil), urls: [vm]))
        }
        let link = home.appending(path: ".local/bin/claude").path
        // Without this link Joy can't tell which version is current, so it offers none.
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link) else { return items }
        let current = URL(fileURLWithPath: target).lastPathComponent
        // A version is either the program itself, or a link to a "bundles/<version>@<hash>" folder.
        let bundles = contents(versions.appending(path: "bundles"))
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? [])
            .filter { $0.wholeMatch(of: #/\d+\.\d+\.\d+/#) != nil }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for name in names {
            let entry = versions.appending(path: name)
            let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: entry.path)) != nil
            let own = bundles.filter { $0.lastPathComponent.hasPrefix(name + "@") }
            let used = isUsed("/claude/versions/" + name) || isUsed("/claude/versions/bundles/" + name + "@")
            let bytes = own.reduce(isLink ? 0 : size(entry)) { $0 + size($1) }
            items.append(Item(choice: Choice(id: name, title: "Claude Code \(name)", detail: String(localized: "Old version"), size: bytes,
                                             locked: name == current ? currentVersion : used ? runningNow : nil),
                              urls: own + [entry]))
        }
        return items
    }
}
