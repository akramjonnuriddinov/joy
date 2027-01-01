import Foundation

/// Claude Code gives its limits only to the status line command. Connecting puts a small script of Joy's there,
/// which saves the limits and then runs the command that was there before, so the status line looks the same.
public struct ClaudeConnection: Sendable {
    public enum State: Sendable { case notInstalled, notConnected, connected }

    public enum Failure: LocalizedError {
        case settings
        public var errorDescription: String? {
            String(localized: "Joy couldn't safely change Claude Code's settings, so it left them alone.")
        }
    }

    private let settings: URL
    private let script: URL
    private let original: URL
    private let backup: URL
    let limits: URL
    static let command = #"bash "$HOME/Library/Application Support/Joy/claude-statusline.sh""#

    public init(home: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        let claude = home.appending(path: ".claude")
        let joy = home.appending(path: "Library/Application Support/Joy")
        // Some people keep settings.json as a link to their dotfiles: change the real file, not the link.
        settings = claude.appending(path: "settings.json").resolvingSymlinksInPath()
        backup = claude.appending(path: "settings.json.before-joy")
        script = joy.appending(path: "claude-statusline.sh")
        original = joy.appending(path: "claude-statusline.original")
        limits = joy.appending(path: "claude-limits.json")
        folder = claude
    }

    private let folder: URL

    public var state: State {
        guard FileManager.default.fileExists(atPath: folder.path) else { return .notInstalled }
        guard let text = try? String(contentsOf: settings, encoding: .utf8), let object = Self.parse(text) else { return .notConnected }
        return Self.statusCommand(object) == Self.command ? .connected : .notConnected
    }

    public func connect() throws {
        guard state == .notConnected else { return }
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: settings.path)
        let text = exists ? try String(contentsOf: settings, encoding: .utf8) : "{}\n"
        let (changed, previous) = try Self.connected(text)

        try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.scriptText.write(to: script, atomically: true, encoding: .utf8)
        if let previous { try previous.write(to: original, atomically: true, encoding: .utf8) } else { try? fm.removeItem(at: original) }
        if exists {
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: settings, to: backup)
        }
        try save(changed)
    }

    /// Puts the earlier status line back. If someone changed it after connecting, it is left alone.
    public func disconnect() throws {
        if state == .connected {
            let previous = try? String(contentsOf: original, encoding: .utf8)
            try save(Self.disconnected(String(contentsOf: settings, encoding: .utf8), previous: previous))
        }
        for file in [script, original, limits] { try? FileManager.default.removeItem(at: file) }
    }

    /// Keeps the file's permissions, because settings can be private.
    private func save(_ text: String) throws {
        let fm = FileManager.default
        let mode = (try? fm.attributesOfItem(atPath: settings.path)[.posixPermissions]) ?? 0o600
        try text.write(to: settings, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: settings.path)
    }

    // MARK: Editing the text, so the order and layout of the user's settings stay as they were

    static func connected(_ text: String) throws -> (text: String, previous: String?) {
        guard var expected = parse(text) else { throw Failure.settings }
        if expected["statusLine"] == nil {
            guard let brace = text.firstIndex(of: "{") else { throw Failure.settings }
            var changed = text
            changed.insert(contentsOf: inserted(comma: !expected.isEmpty), at: text.index(after: brace))
            expected["statusLine"] = ["type": "command", "command": command]
            return (try checked(changed, expected), nil)
        }
        guard let previous = statusCommand(expected) else { throw Failure.settings }
        return (try replacing(previous, with: command, in: text), previous)
    }

    static func disconnected(_ text: String, previous: String?) throws -> String {
        if let previous { return try replacing(command, with: previous, in: text) }
        guard var expected = parse(text) else { throw Failure.settings }
        expected["statusLine"] = nil
        for comma in [true, false] {
            if let range = text.range(of: inserted(comma: comma)) {
                return try checked(text.replacingCharacters(in: range, with: ""), expected)
            }
        }
        throw Failure.settings
    }

    private static func inserted(comma: Bool) -> String {
        "\n  \"statusLine\": {\n    \"type\": \"command\",\n    \"command\": \(literal(command))\n  }" + (comma ? "," : "\n")
    }

    /// Replaces the "command" value inside "statusLine" and nothing else.
    private static func replacing(_ old: String, with new: String, in text: String) throws -> String {
        guard var expected = parse(text), var line = expected["statusLine"] as? [String: Any],
              let start = text.range(of: #""statusLine"\s*:\s*\{"#, options: .regularExpression),
              let field = text.range(of: #""command"\s*:\s*"(?:[^"\\]|\\.)*""#, options: .regularExpression,
                                     range: start.upperBound..<text.endIndex) else { throw Failure.settings }
        line["command"] = new
        expected["statusLine"] = line
        return try checked(text.replacingCharacters(in: field, with: "\"command\": " + literal(new)), expected)
    }

    /// The new text must mean exactly what Joy intended. Otherwise nothing is saved.
    private static func checked(_ text: String, _ expected: [String: Any]) throws -> String {
        guard let result = parse(text), NSDictionary(dictionary: result) == NSDictionary(dictionary: expected) else { throw Failure.settings }
        return text
    }

    private static func parse(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func statusCommand(_ object: [String: Any]) -> String? {
        (object["statusLine"] as? [String: Any])?["command"] as? String
    }

    private static func literal(_ string: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(string)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    static let scriptText = #"""
    #!/bin/bash
    # Written by Joy, the menu bar app. It saves Claude Code's limit percentages for Joy,
    # then runs your own status line command, if you had one. To remove it: Joy > Settings > Disconnect Claude.
    input=$(cat)
    joy="$HOME/Library/Application Support/Joy"
    {
      printf '%s' "$input" | /usr/bin/plutil -extract rate_limits json -o "$joy/claude.$$" - \
        && mv -f "$joy/claude.$$" "$joy/claude-limits.json" || rm -f "$joy/claude.$$"
    } >/dev/null 2>&1
    if [ -s "$joy/claude-statusline.original" ]; then
      printf '%s' "$input" | /bin/bash -c "$(cat "$joy/claude-statusline.original")"
    fi

    """#
}
