import Foundation

/// How much of an AI plan is used: one window for 5 hours, one for 7 days.
public struct Limits: Equatable, Sendable {
    public struct Window: Equatable, Identifiable, Sendable {
        public let id: String
        /// nil when the window has reset since the number was saved.
        public let used: Double?
        public let resets: Date
    }

    public let windows: [Window]
    /// When the numbers were saved, if they aren't live.
    public var savedAt: Date?
}

/// Claude Code sends its limits to the status line script, which saves them to a file for Joy.
public enum ClaudeLimits {
    private struct File: Decodable {
        struct Window: Decodable {
            let used_percentage: Double
            let resets_at: Double
        }
        struct Windows: Decodable {
            let five_hour: Window?
            let seven_day: Window?
        }
        let rate_limits: Windows
        let saved_at: Double
    }

    public static func read(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Limits? {
        (try? Data(contentsOf: home.appending(path: "Library/Application Support/Joy/claude-limits.json")))
            .flatMap { parse($0, now: .now) }
    }

    static func parse(_ data: Data, now: Date) -> Limits? {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let windows = [("5h", file.rate_limits.five_hour), ("7d", file.rate_limits.seven_day)].compactMap { id, w in
            w.map { w -> Limits.Window in
                let resets = Date(timeIntervalSince1970: w.resets_at)
                return .init(id: id, used: resets > now ? w.used_percentage : nil, resets: resets)
            }
        }
        return windows.isEmpty ? nil : Limits(windows: windows, savedAt: Date(timeIntervalSince1970: file.saved_at))
    }
}

/// Codex answers live through its own `codex app-server`. Joy never sees the login.
public enum CodexLimits {
    private struct Answer: Decodable {
        struct Result: Decodable { let rateLimits: Windows }
        struct Windows: Decodable {
            let primary: Window?
            let secondary: Window?
        }
        struct Window: Decodable {
            let usedPercent: Double
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        let id: Int?
        let result: Result?
    }

    public static func read(timeout: Double = 20) -> Limits? {
        let folders = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"]
        guard let program = folders.map({ $0 + "/codex" }).first(where: FileManager.default.isExecutableFile) else { return nil }
        signal(SIGPIPE, SIG_IGN) // if codex quits early, get an error instead of a crash
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["app-server"]
        // Apps opened from Finder get a short PATH, and codex may need node.
        process.environment = ProcessInfo.processInfo.environment
            .merging(["PATH": (folders + ["/usr/bin", "/bin"]).joined(separator: ":")]) { $1 }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        defer { if process.isRunning { process.terminate() } }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        defer { stop.cancel() }

        let messages = """
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"joy","version":"0.1"}}}
        {"method":"initialized"}
        {"id":2,"method":"account/rateLimits/read"}

        """
        guard (try? input.fileHandleForWriting.write(contentsOf: Data(messages.utf8))) != nil else { return nil }
        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return nil } // codex quit or ran out of time
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                if (try? JSONDecoder().decode(Answer.self, from: line))?.id == 2 { return parse(line) }
            }
        }
    }

    static func parse(_ line: Data) -> Limits? {
        guard let limits = (try? JSONDecoder().decode(Answer.self, from: line))?.result?.rateLimits else { return nil }
        let windows = [limits.primary, limits.secondary].compactMap { $0 }.compactMap { w -> Limits.Window? in
            guard let resets = w.resetsAt, let minutes = w.windowDurationMins else { return nil }
            return .init(id: minutes >= 1440 ? "\(minutes / 1440)d" : "\(minutes / 60)h", used: w.usedPercent,
                         resets: Date(timeIntervalSince1970: resets))
        }
        return windows.isEmpty ? nil : Limits(windows: windows)
    }
}
