import Foundation

/// Lets Claude Code ask Joy about the disk (`Joy --mcp`, the Model Context Protocol). It can only read: there is no way to delete anything here.
public enum Ask {
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// Answers one line at a time until Claude closes the connection.
    public static func serve(version: String, history: Data?) {
        while let line = readLine() {
            guard let answer = answer(line, version: version, call: { try call($0, $1, history: history) }) else { continue }
            FileHandle.standardOutput.write(answer + Data("\n".utf8))
        }
    }

    struct Problem: Error { let text: String }

    /// nil for messages that need no answer.
    static func answer(_ line: String, version: String, call: (String, [String: Any]) throws -> String) -> Data? {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            return json(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Not JSON"]])
        }
        guard let id = message["id"], let method = message["method"] as? String else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        func reply(_ result: [String: Any]) -> Data? { json(["jsonrpc": "2.0", "id": id, "result": result]) }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return reply(["protocolVersion": versions.contains(asked) ? asked : versions[0], "capabilities": ["tools": [String: Any]()],
                          "serverInfo": ["name": "joy", "title": "Joy", "version": version], "instructions": instructions])
        case "ping": return reply([:])
        case "tools/list": return reply(["tools": tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            guard tools.contains(where: { $0["name"] as? String == name }) else {
                return json(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool: \(name)"]])
            }
            do {
                return reply(["content": [["type": "text", "text": try call(name, params["arguments"] as? [String: Any] ?? [:])]], "isError": false])
            } catch {
                return reply(["content": [["type": "text", "text": (error as? Problem)?.text ?? error.localizedDescription]], "isError": true])
            }
        default: return json(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unknown method: \(method)"]])
        }
    }

    private static func json(_ object: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) }

    static let instructions = """
        Joy is a Mac menu bar app that knows what fills this disk. These tools only read. Joy can't delete anything through this connection. \
        When something can be cleaned, tell the user to open Joy in the menu bar and choose it there. Don't delete files yourself unless the user asks you to.
        """

    static var tools: [[String: Any]] {
        func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: Any] = [:]) -> [String: Any] {
            ["name": name, "title": title, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "additionalProperties": false] as [String: Any],
             "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false]]
        }
        let path: [String: Any] = ["path": ["type": "string", "description": "A folder inside the home folder, for example ~/Library/Caches. Default: the home folder."]]
        return [
            tool("disk_overview", "Disk overview", "Free space, the size of each kind of developer junk Joy can clean, what happens after cleaning it, and what grew since last week. Start here for questions like “what filled my Mac?”. Takes up to a minute."),
            tool("system_data", "System Data", "The biggest folders that macOS counts as System Data, with a plain explanation of each. Takes up to a minute."),
            tool("folder_sizes", "Folder sizes", "The biggest folders and files directly inside one folder.", path),
            tool("biggest_files", "Biggest files", "The 30 biggest files inside a folder, at any depth.", path),
        ]
    }

    static func call(_ name: String, _ arguments: [String: Any], history: Data?, home: URL = URL(fileURLWithPath: NSHomeDirectory())) throws -> String {
        switch name {
        case "disk_overview": return overview(history)
        case "system_data":
            // Other apps' containers are left out, because macOS would ask the user a question in the middle of a chat.
            let parts = Cleaner.parallel(SystemData.Source.allCases.filter { $0 != .containers && $0 != .groupContainers }) { SystemData.parts($0) }
                .flatMap { $0 }.sorted { $0.size > $1.size }
            return parts.map { "\(text($0.size)) | \($0.title) | \($0.advice)" + ($0.folder.map { " | \($0.path)" } ?? "") }.joined(separator: "\n")
                + "\n\nNot included: ~/Library/Containers and ~/Library/Group Containers. The user can see them in Joy under System Data."
        case "folder_sizes":
            let folder = try folder(arguments, home)
            guard let names = try inTime(work: { try? FileManager.default.contentsOfDirectory(atPath: folder.path) }) else { throw Problem(text: "macOS didn't let Joy read \(folder.path)") }
            let sizes = names.isEmpty ? [:] : SystemData.sizes(names.map { folder.path + "/" + $0 })
            if sizes.isEmpty, !names.isEmpty { throw late }
            return sizes.isEmpty ? "Empty" : sizes.sorted { $0.value > $1.value }.prefix(40).map { "\(text($0.value)) | \($0.key)" }.joined(separator: "\n")
        case "biggest_files":
            let folder = try folder(arguments, home)
            // As above: macOS would ask a question, and the chat would wait for the answer.
            let skipped = Set(["Library/Containers", "Library/Group Containers"].map { home.path + "/" + $0 })
            guard let scan = try inTime(work: { DiskScan.run(folder, smallest: 5_000_000, skipped: skipped) }) else { throw Problem(text: "Couldn't read \(folder.path)") }
            let list = scan.biggest.prefix(30).map { "\(text($0.size)) | \($0.path) | changed \($0.changed.formatted(.iso8601.year().month().day()))" }
            return (list.isEmpty ? ["No files over 5 MB"] : list).joined(separator: "\n")
                + (skipped.contains { $0.hasPrefix(folder.path + "/") } ? "\n\nNot included: ~/Library/Containers and ~/Library/Group Containers" : "")
                + (scan.blocked.isEmpty ? "" : "\n\nmacOS didn't let Joy read \(scan.blocked.count) folders, for example \(scan.blocked[0])")
        default: throw Problem(text: "Unknown tool")
        }
    }

    private static let late = Problem(text: "Joy got no answer in time. macOS may be asking the user to allow access to a folder: ask them to look for that question on the screen, then try again or choose a smaller folder.")

    private final class Box<T>: @unchecked Sendable { var value: T? }

    /// macOS can stop a program in the middle of reading a folder until the user answers a question.
    static func inTime<T>(_ seconds: Double = 60, work: @escaping () -> T) throws -> T {
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { box.value = work(); done.signal() }
        guard done.wait(timeout: .now() + seconds) == .success, let value = box.value else { throw late }
        return value
    }

    /// Only the home folder, also when the path has ".." or a link in it.
    static func folder(_ arguments: [String: Any], _ home: URL) throws -> URL {
        guard var path = arguments["path"] as? String, !path.isEmpty else { return home }
        if path == "~" || path.hasPrefix("~/") { path = home.path + path.dropFirst() }
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath(), top = home.resolvingSymlinksInPath().path
        guard url.path == top || url.path.hasPrefix(top + "/") else { throw Problem(text: "Joy only looks inside the home folder") }
        guard url.hasDirectoryPath else { throw Problem(text: "There's no folder at \(path)") }
        return url
    }

    private static func overview(_ history: Data?) -> String {
        var lines: [String] = []
        if let space = Disk.space() { lines.append("Free: \(text(space.free)) of \(text(space.total))") }
        let results = Cleaner.parallel(Junk.allCases) { ($0, Scanner.measure($0)) }
        lines += ["", "What Joy can clean:"]
        for case let (junk, .size(size)) in results.sorted(by: { bytes($0.1) > bytes($1.1) }) where size > 0 {
            lines.append("\(text(size)) | \(junk.title) | \(junk.isSafe ? "one click in Joy" : "the user picks items in Joy") | \(junk.after)")
        }
        for case let (junk, .unavailable(reason)) in results { lines.append("unknown | \(junk.title) | \(reason)") }
        lines.append("")
        if let growth = history.flatMap({ try? JSONDecoder().decode(History.self, from: $0) })?.growth() {
            lines.append("Change since \(growth.since.formatted(.iso8601.year().month().day())): \(text(growth.total))")
            lines += growth.changes.map { "\($0.bytes > 0 ? "+" : "")\(text($0.bytes)) | \($0.title)" }
        } else {
            lines.append("Joy has no earlier day to compare with yet.")
        }
        return lines.joined(separator: "\n")
    }

    private static func bytes(_ m: Measurement) -> Int64 { if case .size(let size) = m { size } else { 0 } }
    private static func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

/// Adds Joy to Claude Code with Claude's own command, so Joy never edits that file itself.
public struct AskConnection: Sendable {
    let home: URL
    let program: String

    public init(program: String, home: URL = URL(fileURLWithPath: NSHomeDirectory())) { (self.program, self.home) = (program, home) }

    private var claude: String? {
        [home.path + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", home.path + "/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public var isPossible: Bool { claude != nil }

    /// Only when Claude would start this copy of Joy.
    public var isOn: Bool {
        guard let data = try? Data(contentsOf: home.appending(path: ".claude.json")),
              let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let joy = (file["mcpServers"] as? [String: Any])?["joy"] as? [String: Any] else { return false }
        return joy["command"] as? String == program
    }

    public func set(_ on: Bool) throws {
        guard let claude else { throw CleanError.failed(String(localized: "Joy couldn't find Claude Code")) }
        _ = Shell.run(claude, ["mcp", "remove", "--scope", "user", "joy"], timeout: 30) // an older place of Joy
        if on { _ = Shell.run(claude, ["mcp", "add", "--scope", "user", "joy", "--", program, "--mcp"], timeout: 30) }
        if isOn != on { throw CleanError.failed(String(localized: "Claude Code didn't accept the change")) }
    }
}
