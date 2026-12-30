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
        let json = #"{"rate_limits":{"five_hour":{"used_percentage":38.4,"resets_at":1000},"seven_day":{"used_percentage":61,"resets_at":9000}},"saved_at":900}"#
        let limits = ClaudeLimits.parse(Data(json.utf8), now: Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(limits?.windows.map(\.id), ["5h", "7d"])
        XCTAssertEqual(limits?.windows.map(\.used), [nil, 61])
        XCTAssertEqual(limits?.savedAt, Date(timeIntervalSince1970: 900))
        XCTAssertNil(ClaudeLimits.parse(Data("broken".utf8), now: .now))
        XCTAssertNil(ClaudeLimits.parse(Data(#"{"rate_limits":{},"saved_at":1}"#.utf8), now: .now))
    }

    func testReadsCodexLimits() {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":7,"windowDurationMins":300,"resetsAt":1000},"secondary":{"usedPercent":42,"windowDurationMins":10080,"resetsAt":9000}}}}"#
        let limits = CodexLimits.parse(Data(json.utf8))
        XCTAssertEqual(limits?.windows.map(\.id), ["5h", "7d"])
        XCTAssertEqual(limits?.windows.map(\.used), [7, 42])
        XCTAssertNil(CodexLimits.parse(Data(#"{"id":2,"error":{"message":"not logged in"}}"#.utf8)))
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
}
