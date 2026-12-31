import CryptoKit
import XCTest
@testable import JoyCore

final class JoyCoreTests: XCTestCase {
    private let fm = FileManager.default
    private var home: URL!

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appending(path: "joy-test-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: home) }

    private func write(_ path: String, bytes: Int = 100_000) throws {
        let file = home.appending(path: path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: file)
    }

    private func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.appending(path: path).path) }

    func testMeasuresHiddenAndNestedFiles() throws {
        try write(".gradle/caches/a/b/one.jar")
        try write(".gradle/caches/.hidden")
        guard case .size(let size) = Scanner.measure(.gradle, home: home) else { return XCTFail() }
        XCTAssertGreaterThanOrEqual(size, 200_000)
        XCTAssertLessThan(size, 300_000)
    }

    func testToolsThisMacDoesNotHaveAreMissing() throws {
        for junk in Junk.allCases where junk != .docker {
            XCTAssertEqual(Scanner.measure(junk, home: home), .missing, junk.title)
        }
        try write(".codex/generated_images/one/a.png")
        guard case .size = Scanner.measure(.codex, home: home) else { return XCTFail() }
        XCTAssertNoThrow(try Cleaner.clean(.xcode, home: home, isRunning: { _ in false }))
    }

    func testCleansOnlyTheCache() throws {
        try write(".gradle/caches/a/one.jar")
        try write(".gradle/caches/.hidden")
        try write(".gradle/gradle.properties")
        try Cleaner.clean(.gradle, home: home, isRunning: { _ in false })
        XCTAssertEqual(Scanner.measure(.gradle, home: home), .size(0))
        XCTAssertTrue(exists(".gradle/caches"))
        XCTAssertTrue(exists(".gradle/gradle.properties"))
    }

    func testLinkInsideCacheDoesNotDeleteItsTarget() throws {
        try write("Documents/work.txt")
        try write(".gradle/caches/x")
        try fm.createSymbolicLink(at: home.appending(path: ".gradle/caches/link"),
                                  withDestinationURL: home.appending(path: "Documents"))
        try Cleaner.clean(.gradle, home: home, isRunning: { _ in false })
        XCTAssertTrue(exists("Documents/work.txt"))
        XCTAssertFalse(exists(".gradle/caches/link"))
    }

    func testRefusesFolderThatIsALink() throws {
        try write("Documents/work.txt")
        try fm.createDirectory(at: home.appending(path: ".gradle"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appending(path: ".gradle/caches"),
                                  withDestinationURL: home.appending(path: "Documents"))
        XCTAssertThrowsError(try Cleaner.clean(.gradle, home: home, isRunning: { _ in false }))
        XCTAssertTrue(exists("Documents/work.txt"))
    }

    func testRefusesWhileTheAppIsRunning() throws {
        try write(".gradle/caches/x")
        try write("Library/Developer/Xcode/DerivedData/x")
        XCTAssertThrowsError(try Cleaner.clean(.gradle, home: home, isRunning: { _ in true }))
        XCTAssertThrowsError(try Cleaner.clean(.xcode, home: home, isRunning: { _ in true }))
        XCTAssertTrue(exists(".gradle/caches/x"))
        XCTAssertTrue(exists("Library/Developer/Xcode/DerivedData/x"))
    }

    func testNeverCleansYellowItems() throws {
        try write(".codex/generated_images/a.png")
        try write("Library/Developer/CoreSimulator/Devices/a")
        for junk in [Junk.codex, .simulators] {
            XCTAssertThrowsError(try Cleaner.clean(junk, home: home, isRunning: { _ in false })) {
                XCTAssertEqual($0 as? CleanError, .notSafe)
            }
        }
        XCTAssertTrue(exists(".codex/generated_images/a.png"))
        XCTAssertTrue(exists("Library/Developer/CoreSimulator/Devices/a"))
    }

    func testCodexListAndDeleteTouchOnlyChosenFolders() throws {
        try write(".codex/generated_images/one/a.png")
        try write(".codex/generated_images/two/b.png")
        try write(".codex/history.txt")
        try write("Documents/work.txt")
        try fm.createSymbolicLink(at: home.appending(path: ".codex/generated_images/link"),
                                  withDestinationURL: home.appending(path: "Documents"))
        let list = try Choices.list(.codex, home: home)
        XCTAssertEqual(Set(list.map(\.id)), ["one", "two"])
        XCTAssertEqual(list.first?.detail, "1 image")
        XCTAssertNotNil(list.first?.preview)

        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        for bad in ["..", "../history.txt", "", "link", "missing"] {
            XCTAssertThrowsError(try Choices.delete([bad], of: .codex, home: home, trash: remove), bad)
        }
        try Choices.delete(["one"], of: .codex, home: home, trash: remove)
        XCTAssertFalse(exists(".codex/generated_images/one"))
        XCTAssertTrue(exists(".codex/generated_images/two/b.png"))
        XCTAssertTrue(exists(".codex/history.txt"))
        XCTAssertTrue(exists("Documents/work.txt"))
    }

    func testCleansAllPackageFoldersButNothingElse() throws {
        for folder in Junk.packages.folders(home: home) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 5000).write(to: folder.appending(path: "x"))
        }
        try write(".npm/_logs/keep")
        try write("Library/Caches/Other/keep")
        try Cleaner.clean(.packages, home: home, isRunning: { _ in false })
        XCTAssertEqual(Scanner.measure(.packages, home: home), .size(0))
        XCTAssertTrue(exists(".npm/_logs/keep"))
        XCTAssertTrue(exists("Library/Caches/Other/keep"))
    }

    func testClaudeKeepsChatsAndVersionsInUse() throws {
        let versions = ".local/share/claude/versions/"
        for name in ["2.1.9", "2.1.10", "2.1.11", "bundles"] { try write(versions + name) }
        try write("Library/Application Support/Claude/vm_bundles/a/rootfs.img")
        try write("Library/Application Support/Claude/settings.json")
        try write(".claude/projects/chat.jsonl")
        try fm.createDirectory(at: home.appending(path: ".local/bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home.appending(path: ".local/bin/claude").path,
                                  withDestinationPath: home.appending(path: versions + "2.1.11").path)

        let list = try Choices.list(.claude, home: home)
        XCTAssertEqual(list.map(\.id), ["vm", "2.1.11", "2.1.10", "2.1.9"])
        XCTAssertEqual(list[1].locked, "Current version")
        XCTAssertGreaterThanOrEqual(list[2].size, 100_000)

        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        let used: (String) -> Bool = { $0.hasSuffix("2.1.10") }
        for bad in ["2.1.11", "2.1.10", "bundles"] {
            XCTAssertThrowsError(try Choices.delete([bad], of: .claude, home: home, isUsed: used, trash: remove), bad)
        }
        try Choices.delete(["vm", "2.1.9"], of: .claude, home: home, isUsed: used, trash: remove)
        XCTAssertFalse(exists("Library/Application Support/Claude/vm_bundles"))
        XCTAssertFalse(exists(versions + "2.1.9"))
        for kept in ["2.1.10", "2.1.11", "bundles"] { XCTAssertTrue(exists(versions + kept), kept) }
        XCTAssertTrue(exists("Library/Application Support/Claude/settings.json"))
        XCTAssertTrue(exists(".claude/projects/chat.jsonl"))
    }

    func testClaudeVersionsStoredAsLinkedBundles() throws {
        let versions = ".local/share/claude/versions/"
        for name in ["2.1.1", "2.1.10", "2.1.11"] {
            try write(versions + "bundles/\(name)@abc/claude")
            try fm.createSymbolicLink(atPath: home.appending(path: versions + name).path,
                                      withDestinationPath: "bundles/\(name)@abc/claude")
        }
        try fm.createDirectory(at: home.appending(path: ".local/bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home.appending(path: ".local/bin/claude").path,
                                  withDestinationPath: home.appending(path: versions + "2.1.11").path)
        let list = try Choices.list(.claude, home: home)
        XCTAssertEqual(list.map(\.id), ["2.1.11", "2.1.10", "2.1.1"])
        XCTAssertTrue(list.allSatisfy { $0.size >= 100_000 })
        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        XCTAssertThrowsError(try Choices.delete(["2.1.10"], of: .claude, home: home,
                                                isUsed: { $0.contains("bundles/2.1.10@") }, trash: remove))
        try Choices.delete(["2.1.1"], of: .claude, home: home, isUsed: { _ in false }, trash: remove)
        XCTAssertFalse(exists(versions + "bundles/2.1.1@abc"))
        XCTAssertThrowsError(try fm.destinationOfSymbolicLink(atPath: home.appending(path: versions + "2.1.1").path))
        XCTAssertTrue(exists(versions + "2.1.10")) // the link still leads to its program
        XCTAssertTrue(exists(versions + "2.1.11"))
    }

    func testEmulatorGoesWithItsIniFileUnlessRunning() throws {
        for name in ["Pixel_8", "Tablet"] {
            try write(".android/avd/\(name).avd/data.img")
            try write(".android/avd/\(name).ini")
        }
        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        XCTAssertThrowsError(try Choices.delete(["Pixel_8"], of: .emulators, home: home, isUsed: { _ in true }, trash: remove))
        XCTAssertTrue(exists(".android/avd/Pixel_8.avd"))
        try Choices.delete(["Pixel_8"], of: .emulators, home: home, isUsed: { _ in false }, trash: remove)
        XCTAssertFalse(exists(".android/avd/Pixel_8.avd"))
        XCTAssertFalse(exists(".android/avd/Pixel_8.ini"))
        XCTAssertTrue(exists(".android/avd/Tablet.avd/data.img"))
        XCTAssertTrue(exists(".android/avd/Tablet.ini"))
    }

    func testArchivesDeleteOnlyTheChosenOne() throws {
        try write("Library/Developer/Xcode/Archives/2026-12-24/Runner.xcarchive/x")
        try write("Library/Developer/Xcode/Archives/2026-12-24/Runner 2.xcarchive/x")
        XCTAssertEqual(try Choices.list(.archives, home: home).count, 2)
        try Choices.delete(["2026-12-24/Runner 2.xcarchive"], of: .archives, home: home,
                           trash: { try FileManager.default.removeItem(at: $0) })
        XCTAssertEqual(try Choices.list(.archives, home: home).map(\.id), ["2026-12-24/Runner.xcarchive"])
    }

    func testSeesRunningPrograms() {
        XCTAssertTrue(Processes.isUsing("/xctest"))
        XCTAssertFalse(Processes.isUsing("/no-such-program-\(UUID())"))
    }

    func testCodexToolsAreOfferedButNeverChats() throws {
        try write(".cache/codex-runtimes/primary/node")
        try write(".cache/other/keep")
        try write(".codex/sessions/chat.jsonl")
        try write(".codex/generated_images/one/a.png")
        let list = try Choices.list(.codex, home: home)
        XCTAssertEqual(list.map(\.id), ["tools/primary", "one"])
        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        XCTAssertThrowsError(try Choices.delete(["tools/primary"], of: .codex, home: home, isUsed: { _ in true }, trash: remove))
        XCTAssertTrue(exists(".cache/codex-runtimes/primary/node"))
        try Choices.delete(Set(list.map(\.id)), of: .codex, home: home, isUsed: { _ in false }, trash: remove)
        XCTAssertFalse(exists(".cache/codex-runtimes/primary"))
        XCTAssertFalse(exists(".codex/generated_images/one"))
        XCTAssertTrue(exists(".codex/sessions/chat.jsonl"))
        XCTAssertTrue(exists(".cache/other/keep"))
    }

    func testCursorKeepsChatsAndSettings() throws {
        let cursor = "Library/Application Support/Cursor/"
        for path in ["Cache/a", "logs/b", "snapshots/c", "User/globalStorage/state.vscdb", "Local Storage/d"] { try write(cursor + path) }
        try write(".cursor/extensions/e")
        XCTAssertEqual(try Choices.list(.cursor, home: home).map(\.id), ["snapshots", "caches"])
        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        XCTAssertThrowsError(try Choices.delete(["caches"], of: .cursor, home: home, isUsed: { _ in true }, trash: remove))
        try Choices.delete(["caches"], of: .cursor, home: home, isUsed: { _ in false }, trash: remove)
        XCTAssertFalse(exists(cursor + "Cache"))
        XCTAssertFalse(exists(cursor + "logs"))
        XCTAssertTrue(exists(cursor + "snapshots/c"))
        try Choices.delete(["snapshots"], of: .cursor, home: home, isUsed: { _ in false }, trash: remove)
        XCTAssertFalse(exists(cursor + "snapshots"))
        for kept in [cursor + "User/globalStorage/state.vscdb", cursor + "Local Storage/d", ".cursor/extensions/e"] {
            XCTAssertTrue(exists(kept), kept)
        }
    }

    func testNodeModulesByProject() throws {
        // A monorepo with two installs, a plain project, and things that must not be offered.
        try write("Developer/mono/.git/HEAD")
        try write("Developer/mono/package.json")
        try write("Developer/mono/node_modules/a/index.js")
        try write("Developer/mono/packages/web/package.json")
        try write("Developer/mono/packages/web/node_modules/.pnpm/b.js")
        try write("Developer/mono/packages/web/src/app.ts")
        try write("Developer/plain/package.json")
        try write("Developer/plain/node_modules/c/package.json")
        try write("Developer/plain/node_modules/c/node_modules/d/index.js")
        try write("Developer/no-package/node_modules/x.js")
        try write("Library/thing/package.json")
        try write("Library/thing/node_modules/x.js")
        try write(".hidden/package.json")
        try write(".hidden/node_modules/x.js")
        try fm.createSymbolicLink(at: home.appending(path: "Developer/link"), withDestinationURL: home.appending(path: "Library/thing"))
        let old = Date(timeIntervalSince1970: 1_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: home.appending(path: "Developer/plain/package.json").path)

        let list = try Choices.list(.nodeModules, home: home)
        XCTAssertEqual(list.map(\.title), ["plain", "mono"]) // oldest first
        XCTAssertTrue(list[1].detail.contains("pnpm"))
        guard case .size(let size) = Scanner.measure(.nodeModules, home: home) else { return XCTFail() }
        XCTAssertEqual(size, list.reduce(0) { $0 + $1.size })

        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        XCTAssertThrowsError(try Choices.delete([list[1].id], of: .nodeModules, home: home, isUsed: { _ in true }, trash: remove))
        XCTAssertTrue(exists("Developer/mono/node_modules"))
        try Choices.delete([list[1].id], of: .nodeModules, home: home, isUsed: { _ in false }, trash: remove)
        XCTAssertFalse(exists("Developer/mono/node_modules"))
        XCTAssertFalse(exists("Developer/mono/packages/web/node_modules"))
        for kept in ["Developer/mono/packages/web/src/app.ts", "Developer/mono/package.json", "Developer/plain/node_modules/c",
                     "Developer/no-package/node_modules/x.js", "Library/thing/node_modules/x.js", ".hidden/node_modules/x.js"] {
            XCTAssertTrue(exists(kept), kept)
        }
    }

    func testReadsSimulatorsAndLocksRunningOnes() throws {
        let json = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"A","name":"iPhone 17","state":"Booted","dataPath":"/x"},{"udid":"B","name":"iPad","state":"Shutdown","dataPath":"/yy"}]}}"#
        let list = try Choices.parseSimulators(json) { Int64($0.count) }
        XCTAssertEqual(list.map(\.id), ["B", "A"])
        XCTAssertEqual(list.map(\.detail), ["iOS 26.5", "iOS 26.5"])
        XCTAssertEqual(list.map(\.locked), [nil, "Running now"])
        XCTAssertThrowsError(try Choices.delete(["all"], of: .simulators))
    }

    /// Uses the real tools, so it runs only when asked: JOY_SIMULATOR=<udid to delete> swift test
    func testDeletesARealSimulator() throws {
        guard let id = ProcessInfo.processInfo.environment["JOY_SIMULATOR"] else { throw XCTSkip("not asked") }
        let before = try Choices.list(.simulators).map(\.id)
        XCTAssertTrue(before.contains(id))
        try Choices.delete([id], of: .simulators)
        XCTAssertEqual(Set(try Choices.list(.simulators).map(\.id)), Set(before).subtracting([id]))
    }

    func testClearsRealDockerBuildCache() throws {
        guard ProcessInfo.processInfo.environment["JOY_DOCKER"] != nil else { throw XCTSkip("not asked") }
        guard case .size(let before) = Scanner.measure(.docker) else { return XCTFail("Docker isn't running") }
        XCTAssertGreaterThan(before, 0)
        try Cleaner.clean(.docker)
        XCTAssertEqual(Scanner.measure(.docker), .size(0))
    }

    func testWarnsOnceUntilSpaceRecovers() {
        var alert = LowSpaceAlert()
        let steps: [(free: Int64, warn: Bool)] = [
            (150, false), (99, true), (50, false), (105, false), (99, false), (111, false), (99, true), (98, false),
        ]
        for (i, step) in steps.enumerated() {
            XCTAssertEqual(alert.shouldWarn(free: step.free, limit: 100), step.warn, "step \(i)")
        }
    }

    func testReadsClaudeLimitsAndNoticesResets() {
        let json = #"{"five_hour":{"used_percentage":38.4,"resets_at":1000},"seven_day":{"used_percentage":61,"resets_at":9000}}"#
        let now = Date(timeIntervalSince1970: 2000)
        let limits = ClaudeLimits.parse(Data(json.utf8), savedAt: now, now: now)
        XCTAssertEqual(limits?.windows.map(\.id), ["5h", "7d"])
        XCTAssertEqual(limits?.windows.map(\.used), [nil, 61])
        XCTAssertNil(ClaudeLimits.parse(Data("broken".utf8), savedAt: now, now: now))
        XCTAssertNil(ClaudeLimits.parse(Data("{}".utf8), savedAt: now, now: now))
    }

    func testReadsCodexAnswers() {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":7,"windowDurationMins":300,"resetsAt":1000},"secondary":{"usedPercent":42,"windowDurationMins":10080,"resetsAt":9000}}}}"#
        guard case .limits(let limits) = CodexLimits.parse(Data(json.utf8)) else { return XCTFail() }
        XCTAssertEqual(limits.windows.map(\.id), ["5h", "7d"])
        XCTAssertEqual(limits.windows.map(\.used), [7, 42])
        let signedOut = #"{"error":{"code":-32600,"message":"codex account authentication required to read rate limits"},"id":2}"#
        XCTAssertEqual(CodexLimits.parse(Data(signedOut.utf8)), .signedOut)
        XCTAssertEqual(CodexLimits.parse(Data(#"{"id":2,"error":{"message":"offline"}}"#.utf8)), .unavailable)
    }

    // MARK: Connecting Claude

    private func settings() throws -> String { try String(contentsOf: home.appending(path: ".claude/settings.json"), encoding: .utf8) }

    private func setSettings(_ text: String) throws {
        try fm.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        try text.write(to: home.appending(path: ".claude/settings.json"), atomically: true, encoding: .utf8)
    }

    /// Runs the connected status line the way Claude Code does.
    private func statusLine(_ input: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(settings().utf8)) as? [String: Any]
        let command = try XCTUnwrap((object?["statusLine"] as? [String: Any])?["command"] as? String)
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self)
    }

    private let claudeInput = #"{"model":{"display_name":"Ünï \"x\""},"session_name":null,"rate_limits":{"five_hour":{"used_percentage":38.4,"resets_at":4000000000},"seven_day":{"used_percentage":61,"resets_at":4000000000}}}"#

    func testConnectKeepsTheOldStatusLineAndCanBeUndone() throws {
        let before = """
        {
          "model": "opus",
          "env": {"command": "not this one"},
          "statusLine": {
            "type": "command",
            "padding": 2,
            "command": "printf 'a/b \\"q\\" '; wc -c | tr -d ' '"
          },
          "permissions": {"allow": ["Bash(ls:*)"]}
        }

        """
        try setSettings(before)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appending(path: ".claude/settings.json").path)
        let claude = ClaudeConnection(home: home)
        XCTAssertEqual(claude.state, .notConnected)
        try claude.connect()
        XCTAssertEqual(claude.state, .connected)
        XCTAssertTrue(try settings().contains(#""env": {"command": "not this one"}"#))
        XCTAssertEqual(try fm.attributesOfItem(atPath: home.appending(path: ".claude/settings.json").path)[.posixPermissions] as? Int, 0o600)

        // The old command gets the full input, and Joy gets the limits.
        XCTAssertEqual(try statusLine(claudeInput), "a/b \"q\" \(claudeInput.utf8.count)\n")
        XCTAssertEqual(ClaudeLimits.read(home: home)?.windows.map { Int($0.used ?? -1) }, [38, 61])

        // Input without limits keeps the last numbers and leaves no temporary files.
        _ = try statusLine(#"{"model":{}}"#)
        XCTAssertEqual(ClaudeLimits.read(home: home)?.windows.count, 2)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.appending(path: "Library/Application Support/Joy").path).count, 3)

        try claude.connect() // a second time changes nothing
        try claude.disconnect()
        XCTAssertEqual(try settings(), before)
        XCTAssertNil(ClaudeLimits.read(home: home))
    }

    /// Tries a copy of your own settings: JOY_CLAUDE=~/.claude swift test
    func testConnectsACopyOfRealSettings() throws {
        guard let folder = ProcessInfo.processInfo.environment["JOY_CLAUDE"] else { throw XCTSkip("not asked") }
        let real = URL(fileURLWithPath: folder)
        try setSettings(String(contentsOf: real.appending(path: "settings.json"), encoding: .utf8))
        for name in try fm.contentsOfDirectory(atPath: real.path) where name.hasSuffix(".sh") {
            try fm.copyItem(at: real.appending(path: name), to: home.appending(path: ".claude/" + name))
        }
        let before = try settings(), output = try statusLine(claudeInput)
        try ClaudeConnection(home: home).connect()
        XCTAssertNotEqual(try settings(), before)
        XCTAssertEqual(try statusLine(claudeInput), output)
        XCTAssertNotNil(ClaudeLimits.read(home: home))
        try ClaudeConnection(home: home).disconnect()
        XCTAssertEqual(try settings(), before)
    }

    func testConnectWithoutAStatusLine() throws {
        for before in ["{}\n", "{\n  \"model\": \"opus\"\n}\n"] {
            try setSettings(before)
            let claude = ClaudeConnection(home: home)
            try claude.connect()
            XCTAssertEqual(claude.state, .connected)
            XCTAssertEqual(try statusLine(claudeInput), "")
            XCTAssertNotNil(ClaudeLimits.read(home: home))
            try claude.disconnect()
            XCTAssertEqual(try settings(), before)
        }
    }

    func testConnectWithoutSettingsOrClaude() throws {
        XCTAssertEqual(ClaudeConnection(home: home).state, .notInstalled)
        try fm.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        try ClaudeConnection(home: home).connect()
        XCTAssertEqual(ClaudeConnection(home: home).state, .connected)
    }

    func testConnectLeavesUnusualSettingsAlone() throws {
        for odd in ["// comment\n{}", "[1]", #"{"statusLine": "text"}"#, "{ broken"] {
            try setSettings(odd)
            XCTAssertThrowsError(try ClaudeConnection(home: home).connect(), odd)
            XCTAssertEqual(try settings(), odd)
        }
    }

    func testDisconnectLeavesANewerStatusLineAlone() throws {
        try setSettings("{}")
        try ClaudeConnection(home: home).connect()
        let newer = #"{"statusLine": {"type": "command", "command": "echo mine"}}"#
        try setSettings(newer)
        try ClaudeConnection(home: home).disconnect()
        XCTAssertEqual(try settings(), newer)
    }

    func testConnectChangesTheFileBehindALink() throws {
        try write("dotfiles/keep")
        let real = home.appending(path: "dotfiles/settings.json")
        try "{}".write(to: real, atomically: true, encoding: .utf8)
        try fm.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        let link = home.appending(path: ".claude/settings.json")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        try ClaudeConnection(home: home).connect()
        XCTAssertNoThrow(try fm.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains("claude-statusline.sh"))
    }

    func testReadsDockerSizes() {
        XCTAssertEqual(Docker.parseBuildCache("Images|7.209GB\nLocal Volumes|8.8GB\nBuild Cache|24.57GB\n"), 24_570_000_000)
        XCTAssertEqual(Docker.parseSize("586.9kB"), 586_900)
        XCTAssertEqual(Docker.parseSize("0B"), 0)
        XCTAssertNil(Docker.parseSize("what"))
        XCTAssertNil(Docker.parseBuildCache("Images|1GB"))
    }

    func testShellStopsSlowCommands() {
        let start = Date()
        XCTAssertNotEqual(Shell.run("/bin/sleep", ["20"], timeout: 0.5)?.status, 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    // MARK: System Data

    func testReadsFolderSizes() {
        XCTAssertEqual(SystemData.parse("8\t/a b\n  1024\t/c\nbroken\n"), ["/a b": 8192, "/c": 1_048_576])
    }

    func testMakesAppNamesReadable() {
        XCTAssertEqual(SystemData.appName("Notion"), "Notion")
        XCTAssertEqual(SystemData.appName("com.google.antigravity"), "Antigravity")
        XCTAssertEqual(SystemData.appName("6N38VWS5BX.com.company.Some-App"), "Some App")
        XCTAssertEqual(SystemData.appName("com.spotify.client"), "Spotify")
    }

    func testReadsSimulatorSystems() {
        let json = #"{"A":{"version":"26.4","sizeBytes":8000000000,"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-4"},"B":{"version":"1"}}"#
        let parts = SystemData.parseSimulatorSystems(Data(json.utf8))
        XCTAssertEqual(parts.map(\.title), ["iOS 26.4 simulator system"])
        XCTAssertEqual(parts.map(\.size), [8_000_000_000])
    }

    /// Emulators have their own row, so only the rest of .android may be counted here.
    func testSystemDataLeavesOutWhatOtherRowsCover() throws {
        func file(_ path: String, megabytes: Int) throws {
            try write(path)
            try Data(repeating: 1, count: megabytes * 1_048_576).write(to: home.appending(path: path))
        }
        try file(".android/avd/phone.img", megabytes: 8)
        try file(".tool/data", megabytes: 6)
        try file(".small/data", megabytes: 1)
        let parts = SystemData.parts(.hidden, home: home, smallest: 3_000_000)
        XCTAssertEqual(parts.map(\.title), [".tool"])
        XCTAssertEqual(Double(parts.first?.size ?? 0), 6 * 1_048_576, accuracy: 500_000)
    }

    // MARK: Updates

    func testComparesVersions() {
        XCTAssertTrue(Updates.isNewer("0.10", than: "0.9"))
        XCTAssertTrue(Updates.isNewer("1.0", than: "0.99"))
        XCTAssertFalse(Updates.isNewer("0.3", than: "0.3"))
        XCTAssertFalse(Updates.isNewer("0.2", than: "0.3"))
    }

    func testAcceptsOnlySignedUpdates() throws {
        let secret = Curve25519.Signing.PrivateKey(), key = secret.publicKey.rawRepresentation.base64EncodedString()
        let signature = try secret.signature(for: Data("Joy update\n0.4\nabc".utf8)).base64EncodedString()
        func json(_ version: String, _ hash: String) -> Data {
            Data(#"{"version": "\#(version)", "sha256": "\#(hash)", "signature": "\#(signature)"}"#.utf8)
        }
        XCTAssertEqual(Updates.verified(json("0.4", "abc"), key: key)?.version, "0.4")
        XCTAssertNil(Updates.verified(json("0.5", "abc"), key: key), "another version")
        XCTAssertNil(Updates.verified(json("0.4", "abd"), key: key), "another file")
        XCTAssertNil(Updates.verified(json("0.4", "abc"), key: Updates.publicKey), "someone else's key")
        XCTAssertNil(Updates.verified(Data("<html>".utf8), key: key))
    }

    // MARK: History

    private func day(_ n: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: n, hour: 12))! }
    private func used(_ gb: Int64) -> Disk.Space { Disk.Space(free: (500 - gb) * 1_000_000_000, total: 500_000_000_000) }
    private func gb(_ n: Int64) -> JoyCore.Measurement { .size(n * 1_000_000_000) }

    func testGrowthNeedsTwoDays() {
        var history = History()
        history.record([.claude: gb(1)], space: used(100), on: day(1))
        history.record([.claude: gb(9)], space: used(108), on: day(1))
        XCTAssertNil(history.growth(on: day(1)), "the same day twice")
        XCTAssertNil(history.growth(on: day(2)), "not measured yet today")
        XCTAssertTrue(history.hasRecord(on: day(1)))
        XCTAssertFalse(history.hasRecord(on: day(2)))
    }

    func testGrowthSinceLastWeekAddsUp() throws {
        var history = History()
        history.record([.claude: gb(90)], space: used(90), on: day(1)) // too old to matter
        history.record([.claude: gb(1), .xcode: gb(20), .gradle: gb(3)], space: used(100), on: day(3))
        history.record([.claude: gb(50)], space: used(150), on: day(6))
        history.record([.claude: gb(10), .xcode: gb(8), .gradle: .size(3_010_000_000)], space: used(105), on: day(10))
        let growth = try XCTUnwrap(history.growth(on: day(10)))
        XCTAssertEqual(growth.since, Calendar.current.startOfDay(for: day(3)))
        XCTAssertEqual(growth.total, 5_000_000_000)
        XCTAssertEqual(growth.changes.map(\.junk), [.claude, nil, .xcode], "tiny changes are left out")
        XCTAssertEqual(growth.changes.map(\.bytes), [9_000_000_000, 7_990_000_000, -12_000_000_000])
    }

    func testGrowthAfterALongBreakSaysTheRealDate() {
        var history = History()
        history.record([:], space: used(100), on: day(2))
        history.record([:], space: used(120), on: day(25))
        XCTAssertEqual(history.growth(on: day(25))?.since, Calendar.current.startOfDay(for: day(2)))
        XCTAssertEqual(history.growth(on: day(25))?.changes.map(\.title), ["Everything else"])
    }

    func testLowSpaceWarningNamesTheToolThatGrewMost() {
        var history = History()
        history.record([.claude: gb(1), .xcode: gb(20)], space: used(100), on: day(1))
        history.record([.claude: gb(9), .xcode: gb(8)], space: used(96), on: day(2))
        XCTAssertEqual(history.growth(on: day(2))?.grew.map(\.junk), [.claude], "what got smaller didn't fill the Mac")
        XCTAssertEqual(history.growth(on: day(2))?.culprit?.junk, .claude)
        history.record([.claude: gb(9), .xcode: gb(20)], space: used(150), on: day(3))
        XCTAssertNil(history.growth(on: day(3))?.culprit, "mostly something Joy doesn't measure, so it names nothing")
    }

    func testClosedDockerIsUnknownNotEmpty() {
        var history = History()
        history.record([.docker: .unavailable("closed"), .cursor: .missing], space: used(100), on: day(1))
        history.record([.docker: gb(20), .cursor: gb(2)], space: used(102), on: day(2))
        XCTAssertEqual(history.growth(on: day(2))?.changes.map(\.junk), [.cursor], "Docker's 20 GB didn't appear overnight")
        history.record([.docker: gb(23), .cursor: gb(2)], space: used(105), on: day(3))
        XCTAssertEqual(history.growth(on: day(3))?.changes.map(\.junk), [.docker, .cursor])
    }

    func testHistoryIsSavedAndStaysSmall() throws {
        var history = History()
        for n in 0..<100 {
            let date = Calendar.current.date(byAdding: .day, value: n, to: day(1))!
            history.record([.claude: gb(Int64(n))], space: used(100), on: date)
        }
        XCTAssertEqual(history.days.count, History.kept)
        let data = try JSONEncoder().encode(history)
        XCTAssertLessThan(data.count, 10_000)
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: data), history)
    }

    // MARK: Caught in the act

    private func minute(_ n: Double) -> Date { day(5).addingTimeInterval(n * 60) }
    /// One look at the free space, in GB, every minute.
    private func watch(_ free: [Double]) -> Detective {
        var detective = Detective()
        for (i, gb) in free.enumerated() { detective.see(free: Int64(gb * 1e9), at: minute(Double(i))) }
        return detective
    }

    func testDetectiveWaitsUntilTheEatingStops() {
        XCTAssertFalse(watch([100, 97, 96, 96, 96]).isReady, "4 GB is everyday work")
        XCTAssertFalse(watch([100, 97, 94, 91]).isReady, "still eating")
        let done = watch([100, 97, 94, 91, 91, 91])
        XCTAssertTrue(done.isReady)
        XCTAssertEqual(done.missing?.bytes, 9_000_000_000)
        XCTAssertEqual(done.missing?.since, minute(0))
        XCTAssertFalse(watch([100, 91, 91, 99, 99, 99]).isReady, "the space came back")
        XCTAssertTrue(watch((0...52).map { 100 - Double($0) * 0.5 }).isReady, "slow eating that never stops")
        XCTAssertFalse(watch((0...300).map { 100 - Double($0) * 0.05 }).isReady, "3 GB an hour is too slow to be an event")
    }

    func testDetectiveReportsADropOnce() {
        var detective = watch([100, 91, 91, 91])
        XCTAssertTrue(detective.isReady)
        detective.close()
        for n in 4..<30 { detective.see(free: 91_000_000_000, at: minute(Double(n))) }
        XCTAssertNil(detective.missing)
    }

    func testDetectiveIgnoresWhatHappenedBeforeSleep() {
        var detective = watch([100])
        detective.see(free: 80_000_000_000, at: minute(600))
        XCTAssertNil(detective.missing, "ten hours is not an hour")
    }

    func testCaseNamesOnlyAProvenSuspect() {
        let missing = (bytes: Int64(8_000_000_000), since: minute(40))
        func solve(_ before: [Junk: JoyCore.Measurement], _ after: [Junk: JoyCore.Measurement]) -> Case {
            Case.solve(missing: missing, before: before, measuredAt: minute(0), after: after, now: minute(60))
        }
        let docker = solve([.docker: gb(2), .claude: gb(1)], [.docker: gb(9), .claude: gb(2)])
        XCTAssertEqual(docker, Case(suspect: .docker, bytes: 7_000_000_000, since: minute(0), found: minute(60)))
        XCTAssertEqual(solve([.xcode: .missing], [.xcode: gb(8)]).suspect, .xcode, "a new tool")
        let film = solve([.docker: gb(2)], [.docker: gb(5)])
        XCTAssertEqual(film, Case(suspect: nil, bytes: 8_000_000_000, since: minute(40), found: minute(60)), "3 of 8 GB proves nothing")
        XCTAssertNil(solve([.docker: .unavailable("closed")], [.docker: gb(30)]).suspect, "Docker was only opened")
        XCTAssertNil(solve([:], [.docker: gb(30)]).suspect, "never measured before")
    }

    func testCaseRemembersEarlierCrimes() throws {
        var history = History()
        history.record([.claude: gb(1)], space: used(100), on: day(1))
        history.record([.claude: gb(13)], space: used(112), on: day(5))
        func claude(_ n: Int64) -> Case { Case(suspect: .claude, bytes: n * 1_000_000_000, since: minute(0), found: minute(9)).with(history.growth(on: day(5))) }
        XCTAssertEqual(claude(6).earlier?.bytes, 12_000_000_000)
        XCTAssertNil(claude(11).earlier, "nearly all of it is this case")
        XCTAssertEqual(try JSONDecoder().decode(Case.self, from: JSONEncoder().encode(claude(6))), claude(6))
    }
}
