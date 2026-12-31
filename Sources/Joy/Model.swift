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

    /// A newer Joy, once it's found.
    @Published private(set) var update: Updates.Release?
    @Published private(set) var updating = false
    @Published private(set) var updateProblem: String?
    @Published var checksForUpdates: Bool {
        didSet {
            UserDefaults.standard.set(checksForUpdates, forKey: "checksForUpdates")
            if checksForUpdates { checkForUpdate() } else { update = nil }
        }
    }
    @Published private(set) var showsSystemData = false
    /// Biggest first. Grows while Joy is still measuring.
    @Published private(set) var systemData: [SystemData.Part] = []
    @Published private(set) var measuringSystemData = false
    private var systemDataMeasuredAt = Date.distantPast

    @Published private(set) var showsGrowth = false
    /// nil until Joy has seen two different days, and when nothing grew.
    @Published private(set) var growth: History.Growth?
    private var history = History()
    private var triedDailyScanAt = Date.distantPast
    var panelIsOpen = false

    /// The newest case, until it's cleaned, let go or three days old.
    @Published private(set) var caught: Case? {
        didSet { UserDefaults.standard.set(caught.flatMap { try? JSONEncoder().encode($0) }, forKey: "case") }
    }
    @Published private(set) var showsCase = false
    @Published var catches: Bool {
        didSet {
            UserDefaults.standard.set(catches, forKey: "catches")
            if catches { askPermission() }
        }
    }
    private var detective = Detective()
    private var measuredAt: Date?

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

    let notifier = Notifier()
    private var alert = LowSpaceAlert()
    private var lowLimit: Int64 { Int64(lowLimitGB) * 1_000_000_000 }
    var isLow: Bool { (space?.free ?? .max) < lowLimit }

    private var timer: Timer?

    init() {
        UserDefaults.standard.register(defaults: ["lowLimitGB": 20, "notifies": true, "catches": true, "checksForUpdates": true])
        lowLimitGB = max(1, UserDefaults.standard.integer(forKey: "lowLimitGB"))
        notifies = UserDefaults.standard.bool(forKey: "notifies")
        catches = UserDefaults.standard.bool(forKey: "catches")
        checksForUpdates = UserDefaults.standard.bool(forKey: "checksForUpdates")
        caught = UserDefaults.standard.data(forKey: "case").flatMap { try? JSONDecoder().decode(Case.self, from: $0) }
        if let data = UserDefaults.standard.data(forKey: "history"),
           let saved = try? JSONDecoder().decode(History.self, from: data) { history = saved }
    }

    // MARK: What filled my Mac

    /// After every scan and every cleaning, so today's numbers are always the newest.
    private func remember() {
        guard let space else { return }
        history.record(results, space: space)
        growth = history.growth().flatMap { $0.grew.isEmpty ? nil : $0 }
        if growth == nil { showsGrowth = false }
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: "history") }
    }

    /// Joy often stays open for weeks, so it measures once each new day by itself, but never while the panel is being used.
    private func scanIfNewDay() {
        // A drop is looked at first, because it needs the older sizes to compare with.
        guard !panelIsOpen, detective.missing == nil, !history.hasRecord(on: .now), Date.now.timeIntervalSince(triedDailyScanAt) > 3600 else { return }
        triedDailyScanAt = .now
        scan()
    }

    func toggleGrowth() {
        let open = !showsGrowth
        closeChooser()
        message = nil
        showsSettings = false
        showsGrowth = open
    }

    // MARK: Caught in the act

    private func watch() {
        if let caught, caught.found.timeIntervalSinceNow < -3 * 86_400 { dropCase() }
        guard let free = space?.free else { return }
        detective.see(free: free)
        if catches, !panelIsOpen, detective.isReady { scan() }
    }

    /// After every scan. Compares it with the scan before, which only means something when space really disappeared.
    private func solve(before: [Junk: JoyCore.Measurement], measuredAt: Date?) {
        guard let free = space?.free else { return }
        detective.see(free: free)
        guard let missing = detective.missing else { return }
        detective.close()
        guard catches, let measuredAt else { return }
        let found = Case.solve(missing: missing, before: before, measuredAt: measuredAt, after: results).with(growth)
        // An unknown suspect is shown quietly, and never in place of a real one. It's often just a big download.
        guard found.suspect != nil else { if caught?.suspect == nil { caught = found }; return }
        caught = found
        let told = (UserDefaults.standard.array(forKey: "toldAt") as? [Date] ?? []).filter(Calendar.current.isDateInToday)
        guard !panelIsOpen, told.count < 2 else { return }
        UserDefaults.standard.set(told + [Date.now], forKey: "toldAt")
        Task { if await notifier.isAllowed() { await notifier.tell(found) } }
    }

    func toggleCase() {
        let open = !showsCase && caught != nil
        closeChooser()
        message = nil
        showsSettings = false
        showsCase = open
    }

    /// Goes to the normal way of cleaning, which still asks first.
    func followCase() {
        guard let caught, cleaning == nil, !scanning else { return }
        closeChooser()
        guard let suspect = caught.suspect else { return toggleSystemData() }
        if suspect.isSafe { confirming = suspect } else { toggleChooser(suspect) }
    }

    #if !SHARE
    /// open build/Joy.app --args --example shows a poster and a notification with made-up numbers.
    func showExample() {
        let found = Case(suspect: .docker, bytes: 8_400_000_000, since: .now.addingTimeInterval(-1200), found: .now,
                         earlier: .init(bytes: 12_300_000_000, since: .now.addingTimeInterval(-7 * 86_400)))
        caught = found
        Task { if await notifier.isAllowed() { await notifier.tell(found) } }
    }
    #endif

    func dropCase() {
        caught = nil
        showsCase = false
    }

    // MARK: Updates

    /// Once a day. Joy never installs an update by itself, because people should know when an app that deletes files changes.
    private func checkForUpdate(now: Bool = true) {
        if checksForUpdates { Task { await Count.activeOnceToday() } }
        let last = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "updateCheckedAt"))
        let due = abs(last.timeIntervalSinceNow) > 86_400
        guard App.isShared, checksForUpdates, !updating, now || due else { return }
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "updateCheckedAt")
        Task {
            if let found = await Updates.newer(than: App.version, site: App.site) { update = found }
        }
    }

    func installUpdate() {
        guard let update, !updating, cleaning == nil else { return }
        updating = true
        updateProblem = nil
        Task {
            do {
                try await Task.detached { try await Updates.install(update, over: Bundle.main.bundleURL, site: App.site) }.value
                App.restart()
            } catch {
                updateProblem = error.localizedDescription
            }
            updating = false
        }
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
            let culprit = growth.flatMap { growth in
                growth.culprit.map { "\($0.title) \($0.bytes.asChange) since \(GrowthSection.day(growth.since))" }
            }
            Task { await notifier.warn(free: free.asSize, culprit: culprit) }
        }
    }

    func start() {
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.space = Disk.space()
                self?.watch()
                self?.readClaude()
                self?.checkForUpdate(now: false)
                self?.scanIfNewDay()
            }
        }
        checkForUpdate()
        watch()
        if notifies || catches { notificationsBlocked = true; askPermission() } // blocked until macOS answers
        scan()
    }

    func scan() {
        guard !scanning, cleaning == nil else { return }
        refreshLimits(now: true)
        systemDataMeasuredAt = .distantPast
        scanning = true
        message = nil
        closeChooser()
        let before = results, earlier = measuredAt, now = Date.now
        Task {
            await withTaskGroup(of: (Junk, JoyCore.Measurement).self) { group in
                for junk in Junk.allCases {
                    group.addTask(priority: .utility) { (junk, Scanner.measure(junk)) }
                }
                for await (junk, result) in group { results[junk] = result }
            }
            space = Disk.space()
            remember()
            solve(before: before, measuredAt: earlier)
            measuredAt = now
            scanning = false
        }
    }

    func clean(_ junk: Junk) {
        guard junk.isSafe, cleaning == nil, !scanning, !updating else { return }
        closeChooser()
        run(junk) {
            try Cleaner.clean(junk)
        }
    }

    // MARK: System Data

    /// Measured only when the user asks, because it reads many folders. The result is kept for 10 minutes or until “Scan again”.
    func toggleSystemData() {
        let open = !showsSystemData
        closeChooser()
        message = nil
        showsSettings = false
        showsSystemData = open
        guard open, !measuringSystemData, Date.now.timeIntervalSince(systemDataMeasuredAt) > 600 else { return }
        measuringSystemData = true
        Task {
            var parts: [SystemData.Part] = []
            await withTaskGroup(of: [SystemData.Part].self) { group in
                for source in SystemData.Source.allCases {
                    group.addTask(priority: .utility) { SystemData.parts(source) }
                }
                for await found in group {
                    parts = (parts + found).sorted { $0.size > $1.size }
                    // The second time, keep the old list until the new one is complete.
                    if systemData.count <= parts.count { systemData = parts }
                }
            }
            systemData = parts
            systemDataMeasuredAt = .now
            measuringSystemData = false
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
        showsSystemData = false
        showsGrowth = false
        showsCase = false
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
        guard let junk = choosing, confirming == junk, !selected.isEmpty, cleaning == nil, !scanning, !updating else { return }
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
            remember()
            if error == nil, caught?.suspect == junk { dropCase() }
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
