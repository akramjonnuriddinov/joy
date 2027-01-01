import JoyCore
import SwiftUI

/// Everything behind "More tools". It has its own window, so the panel stays small.
@MainActor
final class Tools: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case map, files, duplicates, apps, history, access
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .map: "Disk map"
            case .files: "Biggest files"
            case .duplicates: "Duplicates"
            case .apps: "Remove apps"
            case .history: "Cleaned so far"
            case .access: "What Joy can see"
            }
        }

        var symbol: String {
            switch self {
            case .map: "square.grid.2x2"
            case .files: "doc"
            case .duplicates: "doc.on.doc"
            case .apps: "app.dashed"
            case .history: "clock.arrow.circlepath"
            case .access: "eye"
            }
        }
    }

    let model: Model
    @Published var page: Page? = .map
    @Published private(set) var message: String?
    @Published private(set) var undo: UUID?

    init(model: Model) { self.model = model }

    /// Set from the main thread, read by the threads that scan.
    private final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        var isOn: Bool { lock.withLock { stopped } }
        func now() { lock.withLock { stopped = true } }
    }

    // MARK: One scan for the map, the biggest files and the duplicates

    @Published private(set) var root = URL(fileURLWithPath: NSHomeDirectory())
    @Published private(set) var scan: DiskScan?
    @Published private(set) var scanning = false
    @Published private(set) var counted = 0
    /// The folders opened in the map, from the top.
    @Published var opened: [DiskScan.Node] = []
    private var stop = Stop()

    func startScan(_ folder: URL? = nil) {
        guard !scanning, !finding, !deleting else { return }
        if let folder { root = folder }
        scanning = true
        counted = 0
        scan = nil
        opened = []
        groups = nil
        chosenCopies = []
        clearMessage()
        let stop = Stop(), root = root
        self.stop = stop
        let progress: @Sendable (Int) -> Void = { [weak self] n in Task { @MainActor in if let self { self.counted = max(self.counted, n) } } }
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                DiskScan.run(root, progress: progress, isStopped: { stop.isOn })
            }.value
            guard self.stop === stop, !stop.isOn else { return } // stopped, and maybe started again
            scan = found
            opened = found.map { [$0.tree] } ?? []
            scanning = false
        }
    }

    /// Works right away, also while macOS is waiting for an answer about a folder.
    func stopWork() {
        stop.now()
        scanning = false
        finding = false
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = root
        panel.prompt = String(localized: "Look here")
        if panel.runModal() == .OK, let url = panel.url { startScan(url.resolvingSymlinksInPath()) }
    }

    func url(of node: DiskScan.Node? = nil) -> URL {
        let folder = opened.dropFirst().reduce(root) { $0.appending(path: $1.name) }
        guard let node, node.kind != .rest else { return folder }
        return folder.appending(path: node.name)
    }

    // MARK: Duplicates

    @Published private(set) var groups: [Duplicates.Group]?
    @Published private(set) var finding = false
    @Published private(set) var progress = 0.0
    @Published private(set) var chosenCopies: Set<String> = []
    @Published private(set) var deleting = false

    func findDuplicates() {
        guard let scan, !finding, !deleting else { return }
        finding = true
        progress = 0
        groups = nil
        chosenCopies = []
        clearMessage()
        let stop = Stop()
        self.stop = stop
        let progress: @Sendable (Double) -> Void = { [weak self] p in Task { @MainActor in if let self { self.progress = max(self.progress, p) } } }
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                Duplicates.find(scan.candidates, progress: progress, isStopped: { stop.isOn })
            }.value
            guard self.stop === stop, !stop.isOn else { return }
            groups = found
            finding = false
        }
    }

    /// The last file of a group can't be chosen, so one always stays.
    func canChoose(_ file: DiskScan.File, in group: Duplicates.Group) -> Bool {
        chosenCopies.contains(file.path) || group.files.filter { !chosenCopies.contains($0.path) }.count > 1
    }

    func choose(_ file: DiskScan.File, in group: Duplicates.Group, _ on: Bool) {
        if !on { chosenCopies.remove(file.path) } else if canChoose(file, in: group) { chosenCopies.insert(file.path) }
    }

    /// Everything but the oldest file of each group.
    func chooseCopies(_ on: Bool) {
        chosenCopies = on ? Set((groups ?? []).flatMap { $0.files.dropFirst().map(\.path) }) : []
    }

    var copiesFree: Int64 {
        (groups ?? []).reduce(0) { sum, group in sum + group.files.filter { chosenCopies.contains($0.path) }.reduce(0) { $0 + (group.frees[$1.path] ?? $1.size) } }
    }

    func deleteCopies() {
        guard let groups, !chosenCopies.isEmpty else { return }
        let chosen = chosenCopies, bytes = copiesFree
        delete(String(localized: "Duplicates: \(chosen.count)"), bytes: bytes) { trashed in
            try Duplicates.delete(chosen, from: groups, trashed: trashed)
        } then: { [self] trashed in
            let gone = Set(trashed.map(\.from.path))
            chosenCopies = []
            self.groups = groups.compactMap { $0.without(gone) }
        }
    }

    // MARK: Apps

    @Published private(set) var apps: [Apps.Installed] = []
    @Published private(set) var measuringApps = false
    @Published private(set) var app: Apps.Installed?
    /// nil while Joy is looking.
    @Published private(set) var leftovers: [Apps.Leftover]?
    @Published var chosenLeftovers: Set<String> = []

    func loadApps() {
        guard !measuringApps else { return }
        measuringApps = true
        Task {
            var list = await Task.detached { Apps.list(in: Apps.folders(home: URL(fileURLWithPath: NSHomeDirectory()))) }.value
            // Keep the sizes that are already known while Joy measures again.
            for i in list.indices { if let old = apps.first(where: { $0.id == list[i].id }) { list[i].size = old.size; list[i].lastUsed = old.lastUsed } }
            apps = list
            await withTaskGroup(of: Apps.Installed.self) { group in
                for app in list { group.addTask(priority: .utility) { Apps.measured(app) } }
                for await app in group { if let i = apps.firstIndex(where: { $0.id == app.id }) { apps[i] = app } }
            }
            if let app { self.app = apps.first { $0.id == app.id } }
            measuringApps = false
        }
    }

    func show(_ app: Apps.Installed?) {
        guard !deleting else { return }
        self.app = app
        leftovers = nil
        chosenLeftovers = []
        guard let app else { return }
        clearMessage()
        let all = apps
        Task {
            let found = await Task.detached { Apps.leftovers(of: app, others: all) }.value
            guard self.app?.id == app.id else { return }
            leftovers = found.sorted { ($0.isSure ? 1 : 0, $0.size ?? 0) > ($1.isSure ? 1 : 0, $1.size ?? 0) }
            chosenLeftovers = Set(found.filter(\.isSure).map(\.id))
        }
    }

    var appFrees: Int64 { (app?.size ?? 0) + (leftovers ?? []).filter { chosenLeftovers.contains($0.id) }.reduce(0) { $0 + ($1.size ?? 0) } }

    func removeApp() {
        guard let app, leftovers != nil else { return }
        let chosen = chosenLeftovers
        delete(app.name, bytes: appFrees) { trashed in
            try Apps.remove(app, with: chosen, trashed: trashed)
        } then: { [self] trashed in
            if !trashed.isEmpty { self.app = nil; leftovers = nil }
            loadApps()
        }
    }

    // MARK: Moving to the Trash, and back

    private func delete(_ title: String, bytes: Int64, _ work: @escaping @Sendable ((Trashed) -> Void) throws -> Void,
                        then: @escaping ([Trashed]) -> Void) {
        guard !deleting else { return }
        deleting = true
        clearMessage()
        Task {
            let (problem, trashed, size) = await Task.detached { () -> (String?, [Trashed], Int64) in
                var trashed: [Trashed] = []
                do { try work { trashed.append($0) }; return (nil, trashed, bytes) } catch {
                    // Only count what really went.
                    return (error.localizedDescription, trashed, trashed.reduce(0) { $0 + Disk.size(of: $1.to) })
                }
            }.value
            deleting = false
            if !trashed.isEmpty { model.record(title, bytes: size, trashed: trashed); undo = model.undo }
            message = problem ?? String(localized: "Moved to the Trash. Empty the Trash to free the space.")
            then(trashed)
        }
    }

    func putBack(_ id: UUID) {
        let problem = model.putBack(id)
        undo = nil
        message = problem ?? String(localized: "Back in its old place")
        if problem == nil {
            groups = nil // the list is no longer right
            chosenCopies = []
            if !apps.isEmpty { loadApps() }
        }
    }

    func clearMessage() { message = nil; undo = nil }
}

private extension Duplicates.Group {
    func without(_ gone: Set<String>) -> Duplicates.Group? {
        let left = files.filter { !gone.contains($0.path) }
        return left.count > 1 ? Duplicates.Group(files: left, frees: frees) : nil
    }
}

/// Opens the window, and shows Joy in the Dock only while it's open.
@MainActor
final class ToolsWindow: NSObject, NSWindowDelegate {
    let tools: Tools
    private var window: NSWindow?

    init(model: Model) { tools = Tools(model: model) }

    func show(_ page: Tools.Page? = nil) {
        if let page { tools.page = page }
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Joy"
            window.contentViewController = NSHostingController(rootView: ToolsView(tools: tools, model: tools.model))
            window.setContentSize(NSSize(width: 960, height: 620))
            window.contentMinSize = NSSize(width: 820, height: 480)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        if NSApp.mainMenu == nil { NSApp.mainMenu = Self.menu() }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        tools.stopWork()
        NSApp.setActivationPolicy(.accessory)
    }

    var shown: NSWindow? { window?.isVisible == true ? window : nil }

    /// So ⌘W, ⌘C, ⌘A and ⌘Q work.
    private static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            bar.addItem(item)
        }
        add("Joy", [(String(localized: "Quit"), #selector(NSApplication.terminate(_:)), "q")])
        add(String(localized: "Edit"), [(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"),
                                        (String(localized: "Select all"), #selector(NSText.selectAll(_:)), "a")])
        add(String(localized: "Window"), [(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"),
                                          (String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m")])
        return bar
    }
}
