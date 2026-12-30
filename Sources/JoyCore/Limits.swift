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

/// Read from the file that ClaudeConnection's script saves.
public enum ClaudeLimits {
    private struct File: Decodable {
        struct Window: Decodable {
            let used_percentage: Double
            let resets_at: Double
        }
        let five_hour: Window?
        let seven_day: Window?
    }

    public static func read(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Limits? {
        let url = ClaudeConnection(home: home).limits
        guard let data = try? Data(contentsOf: url),
              let saved = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date else { return nil }
        return parse(data, savedAt: saved, now: .now)
    }

    static func parse(_ data: Data, savedAt: Date, now: Date) -> Limits? {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let windows = [("5h", file.five_hour), ("7d", file.seven_day)].compactMap { id, w in
            w.map { w -> Limits.Window in
                let resets = Date(timeIntervalSince1970: w.resets_at)
                return .init(id: id, used: resets > now ? w.used_percentage : nil, resets: resets)
            }
        }
        return windows.isEmpty ? nil : Limits(windows: windows, savedAt: savedAt)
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
        struct Problem: Decodable { let message: String }
        let id: Int?
        let result: Result?
        let error: Problem?
    }

    public enum Status: Equatable, Sendable {
        case limits(Limits)
        case signedOut
        case notInstalled
        /// Offline, too old, or an account without these limits.
        case unavailable
    }

    private static var folders: [String] {
        let home = NSHomeDirectory()
        let nvm = home + "/.nvm/versions/node"
        let node = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(nvm)/\($0)/bin" }
        return ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.bun/bin", home + "/.volta/bin"]
            + node + ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin"]
    }

    private static func process(_ arguments: [String]) -> Process? {
        guard let folder = folders.first(where: { FileManager.default.isExecutableFile(atPath: $0 + "/codex") }) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: folder + "/codex")
        process.arguments = arguments
        // Apps opened from Finder get a short PATH, and codex may need the node next to it.
        process.environment = ProcessInfo.processInfo.environment
            .merging(["PATH": [folder, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    /// Opens Codex's own sign-in page in the browser and waits until it's done, for up to 5 minutes.
    public static func signIn() {
        guard let process = process(["login"]), (try? process.run()) != nil else { return }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 300, execute: stop)
        process.waitUntilExit()
        stop.cancel()
    }

    public static func read(timeout: Double = 20) -> Status {
        guard let process = process(["app-server"]) else { return .notInstalled }
        signal(SIGPIPE, SIG_IGN) // if codex quits early, get an error instead of a crash
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        do { try process.run() } catch { return .unavailable }
        defer { if process.isRunning { process.terminate() } }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        defer { stop.cancel() }

        let messages = """
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"joy","version":"0.1"}}}
        {"method":"initialized"}
        {"id":2,"method":"account/rateLimits/read"}

        """
        guard (try? input.fileHandleForWriting.write(contentsOf: Data(messages.utf8))) != nil else { return .unavailable }
        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return .unavailable } // codex quit or ran out of time
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                if (try? JSONDecoder().decode(Answer.self, from: line))?.id == 2 { return parse(line) }
            }
        }
    }

    static func parse(_ line: Data) -> Status {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: line) else { return .unavailable }
        if answer.error?.message.contains("account authentication required") == true { return .signedOut }
        guard let limits = answer.result?.rateLimits else { return .unavailable }
        let windows = [limits.primary, limits.secondary].compactMap { $0 }.compactMap { w -> Limits.Window? in
            guard let resets = w.resetsAt, let minutes = w.windowDurationMins else { return nil }
            return .init(id: minutes >= 1440 ? "\(minutes / 1440)d" : "\(minutes / 60)h", used: w.usedPercent,
                         resets: Date(timeIntervalSince1970: resets))
        }
        return windows.isEmpty ? .unavailable : .limits(Limits(windows: windows))
    }
}
