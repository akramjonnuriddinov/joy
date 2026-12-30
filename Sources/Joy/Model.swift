import Foundation
import JoyCore

@MainActor
final class Model: ObservableObject {
    @Published private(set) var space = Disk.space() { didSet { checkSpace() } }
    @Published private(set) var results: [Junk: JoyCore.Measurement] = [:]
    @Published private(set) var scanning = false
    @Published private(set) var cleaning: Junk?
    @Published private(set) var message: String?
    @Published var confirming: Junk?
    @Published private(set) var choosing: Junk?
    /// nil while the list is loading.
    @Published private(set) var choices: [Choice]?
    @Published private(set) var selected: Set<String> = []

    static let limits = [10, 20, 50, 100]
    /// Below this, the menu bar turns red and Joy warns once.
    @Published var lowLimitGB: Int {
        didSet { UserDefaults.standard.set(lowLimitGB, forKey: "lowLimitGB"); checkSpace() }
    }
    @Published var notifies: Bool {
        didSet {
            UserDefaults.standard.set(notifies, forKey: "notifies")
            if notifies { askPermission() }
        }
    }
    @Published private(set) var notificationsBlocked = false
    @Published var showsSettings = false

    @Published private(set) var claude: Limits?
    @Published private(set) var claudeState = ClaudeConnection().state
    /// nil until Codex has answered once.
    @Published private(set) var codex: CodexLimits.Status?
    @Published private(set) var signingIn = false
    /// The tallest the panel may be on the current screen.
    @Published var maxHeight: CGFloat = 800
    private var codexCheckedAt = Date.distantPast

    /// Called when the panel opens. Codex is asked at most once a minute, because it starts a program.
    func refreshLimits(now: Bool = false) {
        readClaude()
        guard now || Date.now.timeIntervalSince(codexCheckedAt) > 60 else { return }
        codexCheckedAt = .now
        Task { 
            // Keep the last numbers if Codex doesn't answer this time.
            let answer = await Task.detached { CodexLimits.read() }.value
            if answer == .unavailable, case .limits? = codex { return }
            codex = answer
        }
    }

    private func readClaude() {
        claudeState = ClaudeConnection().state
        claude = claudeState == .connected ? ClaudeLimits.read() : nil
    }

    func connectClaude() {
        do { try ClaudeConnection().connect() } catch { message = error.localizedDescription }
        readClaude()
    }

    func disconnectClaude() {
        do { try ClaudeConnection().disconnect() } catch { message = error.localizedDescription }
        readClaude()
    }

    func signInCodex() {
        guard !signingIn else { return }
        signingIn = true
        Task {
            await Task.detached { CodexLimits.signIn() }.value
            signingIn = false
            refreshLimits(now: true)
        }
    }

    private let notifier = Notifier()
    private var alert = LowSpaceAlert()
    private var lowLimit: Int64 { Int64(lowLimitGB) * 1_000_000_000 }
    var isLow: Bool { (space?.free ?? .max) < lowLimit }

    private var timer: Timer?

    init() {
        UserDefaults.standard.register(defaults: ["lowLimitGB": 20, "notifies": true])
        lowLimitGB = max(1, UserDefaults.standard.integer(forKey: "lowLimitGB"))
        notifies = UserDefaults.standard.bool(forKey: "notifies")
    }

    private func askPermission() {
        Task {
            notificationsBlocked = await !notifier.isAllowed()
            checkSpace()
        }
    }

    private func checkSpace() {
        guard timer != nil, notifies, !notificationsBlocked, let free = space?.free else { return }
        if alert.shouldWarn(free: free, limit: lowLimit) {
            Task { await notifier.warn(free: free.asSize) }
        }
    }

    func start() {
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.space = Disk.space()
                self?.readClaude()
            }
        }
        if notifies { notificationsBlocked = true; askPermission() } // blocked until macOS answers
        scan()
    }

    func scan() {
        guard !scanning, cleaning == nil else { return }
        refreshLimits(now: true)
        scanning = true
        message = nil
        closeChooser()
        Task {
            await withTaskGroup(of: (Junk, JoyCore.Measurement).self) { group in
                for junk in Junk.allCases {
                    group.addTask(priority: .utility) { (junk, Scanner.measure(junk)) }
                }
                for await (junk, result) in group { results[junk] = result }
            }
            space = Disk.space()
            scanning = false
        }
    }

    func clean(_ junk: Junk) {
        guard junk.isSafe, cleaning == nil, !scanning else { return }
        closeChooser()
        run(junk) {
            try Cleaner.clean(junk)
        }
    }

    // MARK: Choosing exact items

    func toggleChooser(_ junk: Junk) {
        guard cleaning == nil, !scanning else { return }
        let open = choosing != junk
        closeChooser()
        message = nil
        showsSettings = false // one open section at a time keeps the panel short
        if open { choosing = junk; loadChoices(junk) }
    }

    /// Called when the panel closes, so it always opens fresh. A running clean continues.
    func reset() {
        closeChooser()
        showsSettings = false
        message = nil
    }

    func toggleSettings() {
        closeChooser()
        showsSettings.toggle()
    }

    /// Biggest first. Rows that are already clean are only named at the bottom.
    var rows: [Junk] {
        Junk.allCases.filter { !clean.contains($0) && results[$0] != .missing }.sorted { size($0) > size($1) }
    }
    var clean: [Junk] {
        Junk.allCases.filter { results[$0] == .size(0) && cleaning != $0 }
    }
    var found: Int { rows.filter { size($0) > 0 }.count }
    var total: Int64 { rows.reduce(0) { $0 + max(size($1), 0) } }

    private func size(_ junk: Junk) -> Int64 {
        if case .size(let size)? = results[junk] { return size }
        return -1
    }

    private func closeChooser() {
        choosing = nil
        choices = nil
        selected = []
        confirming = nil
    }

    private func loadChoices(_ junk: Junk) {
        choices = nil
        selected = []
        Task {
            let result = await Task.detached { Result { try Choices.list(junk) } }.value
            guard choosing == junk else { return }
            switch result {
            case .success(let list): choices = list
            case .failure(let error): closeChooser(); message = error.localizedDescription
            }
        }
    }

    func select(_ id: String, _ on: Bool) {
        confirming = nil
        if on { selected.insert(id) } else { selected.remove(id) }
    }

    func selectAll(_ on: Bool) {
        selected = on ? Set((choices ?? []).filter { $0.locked == nil }.map(\.id)) : []
    }

    func deleteSelected() {
        guard let junk = choosing, confirming == junk, !selected.isEmpty, cleaning == nil, !scanning else { return }
        let ids = selected
        run(junk, done: junk != .simulators ? "Moved to the Trash. Empty the Trash to free the space." : nil) {
            try Choices.delete(ids, of: junk)
        }
    }

    // MARK: Running a deletion

    private func run(_ junk: Junk, done: String? = nil, _ work: @escaping @Sendable () throws -> Void) {
        confirming = nil
        cleaning = junk
        message = nil
        Task {
            let before = Disk.space()?.free ?? 0
            let error = await Task.detached { () -> String? in
                do { try work(); return nil } catch { return error.localizedDescription }
            }.value
            try? await Task.sleep(for: .seconds(2)) // macOS frees the space a moment later
            results[junk] = await Task.detached { Scanner.measure(junk) }.value
            space = Disk.space()
            let freed = (space?.free ?? 0) - before
            if let error {
                message = error
            } else if let done {
                message = done
            } else if freed > 1_000_000 {
                message = "Freed \(freed.asSize)"
            } else {
                message = "Cleaned. The free space can take a minute to update."
            }
            cleaning = nil
            if choosing == junk { loadChoices(junk) }
        }
    }
}

extension Int64 {
    var asSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}
