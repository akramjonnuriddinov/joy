import Foundation

/// Removes apps together with the files they leave behind.
public enum Apps {
    public struct Installed: Identifiable, Equatable, Sendable {
        public let url: URL
        public let name: String
        public let bundleID: String
        public let version: String
        public var size: Int64 = 0
        public var lastUsed: Date?
        /// Why it can't be removed here.
        public var locked: String?
        public var id: String { url.path }
    }

    public struct Leftover: Identifiable, Equatable, Sendable {
        public let url: URL
        /// nil when macOS doesn't let Joy look inside.
        public let size: Int64?
        /// Found by the app's own ID, so it can't belong to another app.
        /// The rest only has the same name, or can be shared, so Joy doesn't choose it for you.
        public let isSure: Bool
        public var id: String { url.path }
    }

    public static func folders(home: URL) -> [URL] { [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")] }

    /// Without sizes, so the list appears right away. Apple's own apps are left out.
    public static func list(in folders: [URL], isUsed: (String) -> Bool = Processes.isUsing) -> [Installed] {
        folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []).compactMap { url -> Installed? in
                guard url.pathExtension == "app", (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
                      let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")),
                      let id = info["CFBundleIdentifier"] as? String, isGoodID(id), !id.lowercased().hasPrefix("com.apple.") else { return nil }
                let name = url.deletingPathExtension().lastPathComponent
                var app = Installed(url: url, name: name, bundleID: id, version: info["CFBundleShortVersionString"] as? String ?? "")
                if id == "local.joy.app" { app.locked = String(localized: "This is Joy") }
                else if isUsed(url.path + "/") { app.locked = String(localized: "Close \(name) first") }
                else if hasOwnUninstaller(url) { app.locked = String(localized: "Use the app's own uninstaller: it added parts to macOS") }
                return app
            }
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func measured(_ app: Installed) -> Installed {
        var app = app
        app.size = Disk.size(of: app.url)
        app.lastUsed = NSMetadataItem(url: app.url)?.value(forAttribute: "kMDItemLastUsedDate") as? Date
        return app
    }

    /// The ID becomes part of paths, so it must look like one.
    static func isGoodID(_ id: String) -> Bool {
        id.wholeMatch(of: #/[A-Za-z0-9_\-]+(\.[A-Za-z0-9_\-]+)+/#) != nil
    }

    /// Network filters, drivers and similar parts stay behind when only the app is deleted.
    private static func hasOwnUninstaller(_ app: URL) -> Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: app.appending(path: "Contents/Library/SystemExtensions").path)) ?? []).isEmpty
    }

    public static func leftovers(of app: Installed, home: URL = URL(fileURLWithPath: NSHomeDirectory()), others: [Installed]) -> [Leftover] {
        // Two copies of one app use the same files.
        guard isGoodID(app.bundleID), !others.contains(where: { $0.url != app.url && $0.bundleID == app.bundleID }) else { return [] }
        let fm = FileManager.default, library = home.appending(path: "Library"), id = app.bundleID
        var sure = ["Application Support/\(id)", "Caches/\(id)", "Containers/\(id)", "Application Scripts/\(id)", "HTTPStorages/\(id)",
                    "HTTPStorages/\(id).binarycookies", "WebKit/\(id)", "Logs/\(id)", "Cookies/\(id).binarycookies",
                    "Preferences/\(id).plist", "Saved Application State/\(id).savedState", "LaunchAgents/\(id).plist"]
        // Preferences for this Mac only: "<id>.<Mac's ID>.plist"
        sure += ((try? fm.contentsOfDirectory(atPath: library.appending(path: "Preferences/ByHost").path)) ?? [])
            .filter { $0.hasPrefix(id + ".") && $0.dropFirst(id.count + 1).wholeMatch(of: #/[0-9A-Fa-f\-]{36}\.plist/#) != nil }.map { "Preferences/ByHost/" + $0 }
        var unsure = ((try? fm.contentsOfDirectory(atPath: library.appending(path: "Group Containers").path)) ?? [])
            .filter { $0 == "group." + id || $0.wholeMatch(of: #/[A-Z0-9]{10}\.(.+)/#).map { $0.1 == id } == true }.map { "Group Containers/" + $0 }
        // By name, but not when another app has the same name.
        if app.name.count > 2, !app.name.hasPrefix("."), !others.contains(where: { $0.url != app.url && $0.name == app.name }) {
            unsure += ["Application Support/", "Caches/", "Logs/"].map { $0 + app.name }
        }
        let found = [(sure, true), (unsure, false)].flatMap { paths, isSure in paths.map { (URL(fileURLWithPath: library.path + "/" + $0), isSure) } }.filter { url, _ in
            let type = (try? fm.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType
            return type == .typeDirectory || type == .typeRegular // never a link
        }
        return Cleaner.parallel(found) { file in
            let isHidden = file.0.hasDirectoryPath && (try? fm.contentsOfDirectory(atPath: file.0.path)) == nil
            return Leftover(url: file.0, size: isHidden ? nil : Disk.size(of: file.0), isSure: file.1)
        }
    }

    /// The app goes first. If macOS refuses, its files stay too.
    public static func remove(_ app: Installed, with chosen: Set<String>, home: URL = URL(fileURLWithPath: NSHomeDirectory()),
                              folders: [URL]? = nil, isUsed: (String) -> Bool = Processes.isUsing,
                              trash: (URL) throws -> URL? = Choices.toTrash, trashed: (Trashed) -> Void = { _ in }) throws {
        // Look again: only apps Joy listed itself, that aren't open now, and only files it would offer.
        let all = list(in: folders ?? Self.folders(home: home), isUsed: isUsed)
        guard let now = all.first(where: { $0.id == app.id && $0.bundleID == app.bundleID }) else {
            throw CleanError.failed(String(localized: "“\(app.name)” has changed. Look at the list again."))
        }
        if let locked = now.locked { throw CleanError.failed(locked) }
        let files = leftovers(of: now, home: home, others: all).filter { chosen.contains($0.id) }
        do {
            if let place = try trash(now.url) { trashed(Trashed(from: now.url, to: place)) }
        } catch {
            throw CleanError.failed(String(localized: "macOS didn't let Joy remove “\(app.name)”. Move it to the Trash in Finder, which can ask for your password. Joy left its files alone."))
        }
        var failed = 0
        for file in files {
            do { if let place = try trash(file.url) { trashed(Trashed(from: file.url, to: place)) } } catch { failed += 1 }
        }
        if failed > 0 { throw CleanError.failed(String(localized: "The app is gone, but some files couldn't be moved: \(failed)")) }
    }
}

/// What macOS lets Joy see.
public enum Access {
    /// This file can only be opened with Full Disk Access, and trying it never opens a question.
    public static var hasFullDiskAccess: Bool {
        let file = open(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if file >= 0 { close(file) }
        return file >= 0
    }
}
