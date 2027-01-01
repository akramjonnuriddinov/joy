import XCTest
@testable import JoyCore

/// The tools that can touch more than developer caches: what they may delete, and what they must never delete.
final class ToolsTests: XCTestCase {
    private let fm = FileManager.default
    private var home: URL!
    private var bin: URL { home.appending(path: "bin-for-tests") }

    override func setUpWithError() throws {
        // The real path, without the /var link, because scans report real paths.
        home = URL(fileURLWithPath: fm.temporaryDirectory.path.replacingOccurrences(of: "/var/", with: "/private/var/")).appending(path: "joy-tools-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: home) }

    @discardableResult
    private func write(_ path: String, bytes: Int = 100_000, _ value: UInt8 = 1) throws -> String {
        let file = home.appending(path: path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: value, count: bytes).write(to: file)
        return file.path
    }

    private func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.appending(path: path).path) }

    private func trash(_ url: URL) throws -> URL? {
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let place = bin.appending(path: UUID().uuidString + "-" + url.lastPathComponent)
        try fm.moveItem(at: url, to: place)
        return place
    }

    // MARK: Preview

    func testPreviewListsExactlyWhatCleanDeletes() throws {
        try write("Library/Developer/Xcode/DerivedData/App-abc/x", bytes: 300_000)
        try write("Library/Developer/Xcode/DerivedData/Other-def/x")
        let list = Cleaner.preview(.xcode, home: home)
        XCTAssertEqual(list.map(\.url.lastPathComponent), ["App-abc", "Other-def"])
        guard case .size(let size) = Scanner.measure(.xcode, home: home) else { return XCTFail() }
        XCTAssertEqual(list.reduce(0) { $0 + $1.size }, size)
        try Cleaner.clean(.xcode, home: home, isRunning: { _ in false })
        XCTAssertTrue(list.allSatisfy { !fm.fileExists(atPath: $0.url.path) })

        try write(".cargo/registry/cache/a.crate")
        try write(".cargo/bin/my-tool")
        try write(".cache/uv/x")
        XCTAssertEqual(Set(Cleaner.preview(.packages, home: home).map(\.url.path)),
                       [home.path + "/.cargo/registry/cache", home.path + "/.cache/uv"])
        try Cleaner.clean(.packages, home: home, isRunning: { _ in false })
        XCTAssertTrue(exists(".cargo/bin/my-tool"), "installed programs stay")
        XCTAssertTrue(Cleaner.preview(.archives, home: home).isEmpty)
    }

    func testEveryKindSaysWhatHappensAfter() {
        for junk in Junk.allCases { XCTAssertFalse(junk.after.isEmpty); XCTAssertFalse(junk.explanation.isEmpty) }
    }

    // MARK: More developer tools

    func testJetBrainsKeepsLocalHistory() throws {
        for part in ["index", "caches", "LocalHistory", "vcs-log", "projects"] { try write("Library/Caches/JetBrains/PhpStorm2026.2/\(part)/x") }
        try write("Library/Caches/Google/AndroidStudio2025.3.2/index/x")
        try write("Library/Caches/Google/Chrome/index/x")
        try write("Library/Caches/JetBrains/Daemon/index/x")
        let list = try Choices.list(.jetbrains, home: home)
        XCTAssertEqual(list.map(\.title), ["PhpStorm 2026.2", "Android Studio 2025.3.2"])
        XCTAssertEqual(list[0].paths.map(\.lastPathComponent), ["index", "vcs-log"])
        XCTAssertThrowsError(try Choices.delete([list[0].id], of: .jetbrains, home: home, isUsed: { $0 == "/PhpStorm" }, trash: trash))
        try Choices.delete(Set(list.map(\.id)), of: .jetbrains, home: home, isUsed: { _ in false }, trash: trash)
        XCTAssertFalse(exists("Library/Caches/JetBrains/PhpStorm2026.2/index"))
        for path in ["JetBrains/PhpStorm2026.2/LocalHistory/x", "JetBrains/PhpStorm2026.2/caches/x", "JetBrains/PhpStorm2026.2/projects/x",
                     "Google/Chrome/index/x", "JetBrains/Daemon/index/x"] { XCTAssertTrue(exists("Library/Caches/" + path), path) }
    }

    func testRustOnlyOffersCargosOwnFolders() throws {
        try fm.createDirectory(at: home.appending(path: ".cargo"), withIntermediateDirectories: true)
        try write("code/game/Cargo.toml"); try write("code/game/target/CACHEDIR.TAG"); try write("code/game/target/debug/game")
        try write("code/other/target/photo.jpg"); try write("code/other/Cargo.toml") // not made by Cargo
        try write("code/java/target/CACHEDIR.TAG")                                  // no Cargo.toml
        let list = try Choices.list(.rust, home: home)
        XCTAssertEqual(list.map(\.title), ["game"])
        try Choices.delete([list[0].id], of: .rust, home: home, isUsed: { _ in false }, trash: trash)
        XCTAssertFalse(exists("code/game/target"))
        XCTAssertTrue(exists("code/game/Cargo.toml") && exists("code/other/target/photo.jpg") && exists("code/java/target/CACHEDIR.TAG"))
    }

    func testDeviceFiles() throws {
        try write("Library/Developer/Xcode/iOS DeviceSupport/iPhone15,2 26.4 (23E244)/Symbols/x")
        try write("Library/Developer/Xcode/UserData/keep")
        let list = try Choices.list(.deviceSupport, home: home)
        XCTAssertEqual(list.map(\.title), ["iPhone15,2 26.4 (23E244)"])
        XCTAssertThrowsError(try Choices.delete([list[0].id], of: .deviceSupport, home: home, isUsed: { _ in true }, trash: trash))
        try Choices.delete([list[0].id], of: .deviceSupport, home: home, isUsed: { _ in false }, trash: trash)
        XCTAssertEqual(Scanner.measure(.deviceSupport, home: home), .size(0))
        XCTAssertTrue(exists("Library/Developer/Xcode/UserData/keep"))
    }

    func testSimulatorSystemsLockTheNewestAndTheRunning() throws {
        func system(_ kind: String, _ version: String, _ extra: String = "") -> String {
            #"{"version":"\#(version)","sizeBytes":8000000000,"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.\#(kind)-\#(version.replacing(".", with: "-"))"\#(extra)}"#
        }
        let json = "{\"A\":\(system("iOS", "26.4", ",\"lastUsedAt\":\"2026-12-05T17:39:35Z\"")),\"B\":\(system("iOS", "26.10")),\"C\":\(system("iOS", "26.5")),\"D\":\(system("watchOS", "11.0")),\"E\":\(system("iOS", "18.0", ",\"deletable\":false"))}"
        let devices = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"1","name":"iPhone","state":"Booted","dataPath":"/x"}]}}"#
        let list = try Choices.parseSimulatorSystems(json, devices: devices)
        let locked = Dictionary(uniqueKeysWithValues: list.map { ($0.title, $0.locked) })
        XCTAssertEqual(locked["iOS 26.10"], Choices.newestSystem, "26.10 is newer than 26.5")
        XCTAssertEqual(locked["iOS 26.5"], Choices.runningNow)
        XCTAssertEqual(locked["watchOS 11.0"], Choices.newestSystem, "the only watchOS")
        XCTAssertNotNil(locked["iOS 18.0"]!)
        XCTAssertNil(locked["iOS 26.4"]!)
        XCTAssertTrue(list.first { $0.title == "iOS 26.4" }!.detail.hasPrefix("Last used"))
    }

    // MARK: History and putting back

    func testPutsBackAndNeverReplaces() throws {
        try write(".codex/generated_images/one/a.png")
        try write(".codex/generated_images/two/b.png")
        var trashed: [Trashed] = []
        try Choices.delete(["one", "two"], of: .codex, home: home, trash: trash) { trashed.append($0) }
        XCTAssertEqual(trashed.count, 2)
        var journal = Journal()
        let entry = journal.add("Codex files", bytes: 200_000, trashed: trashed)
        journal.add("Docker", bytes: 1_000_000)
        XCTAssertEqual(journal.total, 1_200_000)
        XCTAssertTrue(entry.canPutBack)
        XCTAssertFalse(journal.entries[0].canPutBack, "deleted right away")

        try write(".codex/generated_images/one/new.png") // Codex made the folder again
        XCTAssertFalse(entry.canPutBack)
        XCTAssertThrowsError(try journal.putBack(entry.id))
        XCTAssertTrue(exists(".codex/generated_images/one/new.png"))
        try fm.removeItem(at: home.appending(path: ".codex/generated_images/one"))
        try journal.putBack(entry.id)
        XCTAssertTrue(exists(".codex/generated_images/one/a.png") && exists(".codex/generated_images/two/b.png"))
        XCTAssertEqual(journal.total, 1_000_000, "it isn't cleaned any more")

        let file = home.appending(path: "a/cleaned.json")
        journal.save(file)
        XCTAssertEqual(Journal.load(file).total, 1_000_000)
        for _ in 0..<600 { journal.add("x", bytes: 1) }
        XCTAssertEqual(journal.entries.count, 500)
        XCTAssertEqual(journal.total, 1_000_600)
    }

    // MARK: Disk scan and map

    func testScanAddsUpAndSkipsLinks() throws {
        try write("Movies/film.mov", bytes: 3_000_000)
        try write("Movies/small.txt", bytes: 5000)
        try write("Library/Caches/App/big", bytes: 2_000_000)
        try write("Developer/x/node_modules/lib.js", bytes: 1_500_000)
        try write("top.bin", bytes: 1_200_000)
        try write("Fun.app/Contents/big", bytes: 1_100_000)
        for path in ["go/pkg/mod/text/photo.jpg", "work/site/public/photo.jpg", "sdk/flutter/bin/photo.jpg", "work/holiday/photo.jpg"] { try write(path, bytes: 1_010_000) }
        try write("work/site/package.json", bytes: 10); try write("sdk/flutter/.git/HEAD", bytes: 10)
        try fm.createSymbolicLink(at: home.appending(path: "link"), withDestinationURL: home.appending(path: "Movies"))
        try fm.linkItem(at: home.appending(path: "Movies/film.mov"), to: home.appending(path: "Movies/same-file.mov"))
        try fm.createDirectory(at: home.appending(path: "secret"), withIntermediateDirectories: true)
        try write("secret/x")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: home.appending(path: "secret").path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appending(path: "secret").path) }

        let scan = try XCTUnwrap(DiskScan.run(home, smallest: 1_000_000))
        XCTAssertEqual(scan.blocked, [home.path + "/secret"])
        let du = try XCTUnwrap(Shell.run("/usr/bin/du", ["-sk", home.path], timeout: 20)?.output.split(separator: "\t").first.flatMap { Int64($0) }) * 1024
        XCTAssertEqual(Double(scan.tree.size), Double(du), accuracy: 100_000, "the same as du")
        func check(_ node: DiskScan.Node) {
            if !node.children.isEmpty { XCTAssertEqual(node.children.reduce(0) { $0 + $1.size }, node.size, node.name) }
            node.children.forEach(check)
        }
        check(scan.tree)
        XCTAssertEqual(scan.tree.children.first?.name, "Movies")
        XCTAssertTrue(scan.tree.children.first { $0.name == "Fun.app" }!.children.isEmpty, "an app is one thing")
        XCTAssertEqual(scan.biggest.count, 9)
        let candidates = Set(scan.candidates.map { ($0.path as NSString).lastPathComponent })
        XCTAssertEqual(candidates.subtracting(["film.mov", "same-file.mov"]), ["top.bin", "photo.jpg"], "nothing from Library, node_modules or apps")
        XCTAssertEqual(scan.candidates.filter { $0.path.hasSuffix(".jpg") }.map(\.path), [home.path + "/work/holiday/photo.jpg"], "never from code projects")
        XCTAssertNil(DiskScan.run(home, isStopped: { true }))
        let less = try XCTUnwrap(DiskScan.run(home, smallest: 1_000_000, skipped: [home.path + "/Library/Caches", home.path + "/Movies"]))
        XCTAssertFalse(less.biggest.contains { $0.path.contains("/Movies/") || $0.path.contains("/Library/Caches/") })
    }

    func testTreemapFillsTheArea() {
        let sizes: [Int64] = [600, 600, 400, 300, 200, 200, 100, 0], area = CGRect(x: 10, y: 20, width: 600, height: 400)
        let boxes = Treemap.layout(sizes, in: area)
        XCTAssertEqual(boxes.count, sizes.count)
        for (size, box) in zip(sizes, boxes) {
            XCTAssertEqual(Double(box.width * box.height), Double(size) * 100, accuracy: 0.01)
            if size > 0 { XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(box)); XCTAssertLessThan(max(box.width / box.height, box.height / box.width), 4) }
        }
        for i in 0..<7 { for j in 0..<i { let both = boxes[i].insetBy(dx: 0.01, dy: 0.01).intersection(boxes[j]); XCTAssertTrue(both.isNull || both.isEmpty) } }
        XCTAssertEqual(Treemap.layout([], in: area), [])
        XCTAssertEqual(Treemap.layout([5], in: .zero), [.zero])
    }

    // MARK: Duplicates

    private func files(_ paths: String...) -> [DiskScan.File] {
        paths.map { path in
            let a = try! fm.attributesOfItem(atPath: home.path + "/" + path)
            return DiskScan.File(path: home.path + "/" + path, size: a[.size] as! Int64, length: a[.size] as! Int64, changed: a[.modificationDate] as! Date)
        }
    }

    func testFindsOnlyRealCopies() throws {
        try write("a.mov", bytes: 2_000_000); try write("b/a copy.mov", bytes: 2_000_000)
        try write("different.mov", bytes: 2_000_000)
        // Same size, beginning and end, but one byte in the middle is different.
        let file = try FileHandle(forWritingTo: home.appending(path: "different.mov")); try file.seek(toOffset: 1_000_000); try file.write(contentsOf: Data([9])); try file.close()
        try write("short.mov", bytes: 1_900_000)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: home.appending(path: "b/a copy.mov").path)
        let groups = try XCTUnwrap(Duplicates.find(files("a.mov", "b/a copy.mov", "different.mov", "short.mov")))
        XCTAssertEqual(groups.map { $0.files.map { ($0.path as NSString).lastPathComponent } }, [["a copy.mov", "a.mov"]], "oldest first")
        XCTAssertGreaterThan(groups[0].spare, 1_900_000)
        XCTAssertNil(Duplicates.find(files("a.mov", "b/a copy.mov"), isStopped: { true }))
    }

    func testFinderCopiesShareTheirSpace() throws {
        let a = try write("a.mov", bytes: 4_000_000)
        try fm.copyItem(atPath: a, toPath: home.path + "/clone.mov") // APFS makes a clone
        try XCTSkipIf(Duplicates.ownSize(a) == nil, "this disk can't tell")
        let group = try XCTUnwrap(Duplicates.find(files("a.mov", "clone.mov"))?.first)
        XCTAssertLessThan(group.spare, 100_000, "deleting the clone frees almost nothing")
    }

    func testOneCopyAlwaysStays() throws {
        for name in ["1", "2", "3"] { try write(name, bytes: 2_000_000) }
        let groups = try XCTUnwrap(Duplicates.find(files("1", "2", "3")))
        let all = Set(groups[0].files.map(\.path))
        XCTAssertThrowsError(try Duplicates.delete(all, from: groups, trash: trash), "all three")
        XCTAssertTrue(exists("1") && exists("2") && exists("3"))

        try write("2", bytes: 2_000_000, 7) // changed after the search
        XCTAssertThrowsError(try Duplicates.delete([home.path + "/2"], from: groups, trash: trash))
        XCTAssertTrue(exists("2"))

        try fm.removeItem(at: home.appending(path: "1")) // the one that should stay is gone, 3 is the last one
        XCTAssertThrowsError(try Duplicates.delete([home.path + "/3", home.path + "/2"], from: groups, trash: trash))
        XCTAssertTrue(exists("3"))

        try write("1", bytes: 2_000_000); try fm.removeItem(at: home.appending(path: "2"))
        try fm.createSymbolicLink(atPath: home.path + "/2", withDestinationPath: home.path + "/1") // a link to the file that stays
        XCTAssertThrowsError(try Duplicates.delete([home.path + "/2"], from: groups, trash: trash))
        try Duplicates.delete([home.path + "/3"], from: groups, trash: trash)
        XCTAssertTrue(exists("1") && !exists("3"))
    }

    // MARK: Apps

    private func app(_ name: String, _ id: String, folder: String = "Applications") throws {
        try write("\(folder)/\(name).app/Contents/MacOS/\(name)")
        try (["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"] as NSDictionary).write(to: home.appending(path: "\(folder)/\(name).app/Contents/Info.plist"))
    }

    func testUninstallFindsOnlyTheAppsOwnFiles() throws {
        try app("Paint", "com.studio.paint"); try app("Paint Pro", "com.studio.paint.pro"); try app("Safari", "com.apple.Safari")
        try app("Bad", "../../Documents"); try app("Joy", "local.joy.app")
        try write("Library/Caches/com.studio.paint/x"); try write("Library/Caches/com.studio.paint.pro/x")
        try write("Library/Preferences/com.studio.paint.plist"); try write("Library/Preferences/com.studio.paint.pro.plist")
        let mac = "12345678-1234-1234-1234-123456789ABC"
        try write("Library/Preferences/ByHost/com.studio.paint.\(mac).plist"); try write("Library/Preferences/ByHost/com.studio.paint.pro.\(mac).plist")
        try write("Library/Application Support/Paint/drawings"); try write("Library/Application Support/Paint Pro/drawings")
        try write("Library/Group Containers/ABCDE12345.com.studio.paint/x"); try write("Library/Group Containers/ABCDE12345.com.studio.paint.pro/x")
        try write("Documents/work.txt")
        try fm.createDirectory(at: home.appending(path: "Library/Logs"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appending(path: "Library/Logs/Paint"), withDestinationURL: home.appending(path: "Documents"))

        let folders = [home.appending(path: "Applications")]
        let apps = Apps.list(in: folders, isUsed: { _ in false })
        XCTAssertEqual(apps.map(\.name), ["Joy", "Paint", "Paint Pro"], "not Apple's apps, and no strange IDs")
        XCTAssertNotNil(apps[0].locked)
        let paint = apps[1], found = Apps.leftovers(of: paint, home: home, others: apps)
        func names(_ sure: Bool) -> Set<String> { Set(found.filter { $0.isSure == sure }.map { String($0.id.dropFirst(home.path.count + 9)) }) }
        XCTAssertEqual(names(true), ["Caches/com.studio.paint", "Preferences/com.studio.paint.plist", "Preferences/ByHost/com.studio.paint.\(mac).plist"])
        XCTAssertEqual(names(false), ["Application Support/Paint", "Group Containers/ABCDE12345.com.studio.paint"])

        XCTAssertThrowsError(try Apps.remove(paint, with: [], home: home, folders: folders, isUsed: { _ in true }, trash: trash), "it's open")
        struct No: Error {}
        XCTAssertThrowsError(try Apps.remove(paint, with: Set(found.map(\.id)), home: home, folders: folders, isUsed: { _ in false }, trash: { _ in throw No() }))
        XCTAssertTrue(exists("Library/Caches/com.studio.paint/x"), "macOS refused the app, so its files stay")

        var trashed: [Trashed] = []
        let chosen = Set(found.filter(\.isSure).map(\.id)).union([home.path + "/Documents", home.path + "/Library/Caches/com.studio.paint.pro"])
        try Apps.remove(paint, with: chosen, home: home, folders: folders, isUsed: { _ in false }, trash: trash) { trashed.append($0) }
        XCTAssertEqual(trashed.count, 4)
        XCTAssertFalse(exists("Applications/Paint.app") || exists("Library/Caches/com.studio.paint"))
        for path in ["Documents/work.txt", "Library/Application Support/Paint/drawings", "Library/Caches/com.studio.paint.pro/x", "Applications/Paint Pro.app"] { XCTAssertTrue(exists(path), path) }

        var journal = Journal()
        try journal.putBack(journal.add("Paint", bytes: 1, trashed: trashed).id)
        XCTAssertTrue(exists("Applications/Paint.app/Contents/MacOS/Paint") && exists("Library/Caches/com.studio.paint/x"))
    }

    func testTwoCopiesOfAnAppKeepTheirSharedFiles() throws {
        try app("Paint", "com.studio.paint"); try app("Paint", "com.studio.paint", folder: "Applications/Old")
        try write("Library/Caches/com.studio.paint/x")
        let apps = Apps.list(in: [home.appending(path: "Applications"), home.appending(path: "Applications/Old")], isUsed: { _ in false })
        XCTAssertEqual(apps.count, 2)
        XCTAssertTrue(Apps.leftovers(of: apps[0], home: home, others: apps).isEmpty)
    }

    // MARK: Claude

    private func ask(_ line: String) throws -> [String: Any]? {
        guard let data = Ask.answer(line, version: "9", call: { name, arguments in "\(name) \(arguments["path"] ?? "")" }) else { return nil }
        XCTAssertFalse(data.contains(10), "one line for each answer")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testAnswersClaude() throws {
        let hello = try XCTUnwrap(ask(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
        XCTAssertEqual((hello["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNil(try ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        let tools = try XCTUnwrap((ask(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 4)
        XCTAssertTrue(tools.allSatisfy { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true })
        let result = try XCTUnwrap(ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"folder_sizes","arguments":{"path":"~/x"}}}"#)?["result"] as? [String: Any])
        XCTAssertEqual((result["content"] as? [[String: Any]])?.first?["text"] as? String, "folder_sizes ~/x")
        XCTAssertNotNil(try ask(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"delete"}}"#)?["error"])
        XCTAssertNotNil(try ask(#"{"jsonrpc":"2.0","id":4,"method":"nothing"}"#)?["error"])
        XCTAssertNotNil(try ask("hello")?["error"])
    }

    func testClaudeNeverWaitsForever() throws {
        XCTAssertEqual(try Ask.inTime(5) { 7 }, 7)
        let start = Date()
        XCTAssertThrowsError(try Ask.inTime(0.2) { Thread.sleep(forTimeInterval: 3) }) { XCTAssertTrue(($0 as? Ask.Problem)?.text.contains("allow access") == true) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testClaudeSeesOnlyTheHomeFolder() throws {
        try write("code/big.bin", bytes: 6_000_000)
        try fm.createSymbolicLink(atPath: home.path + "/out", withDestinationPath: "/etc")
        for bad in ["/etc", "~/..", "~/code/../../..", "~/out", home.path + "-other", "~/missing"] {
            XCTAssertThrowsError(try Ask.folder(["path": bad], home), bad)
        }
        XCTAssertTrue(try Ask.call("folder_sizes", ["path": "~/code"], history: nil, home: home).contains("big.bin"))
        XCTAssertTrue(try Ask.call("biggest_files", [:], history: nil, home: home).contains("/code/big.bin"))
    }

    /// JOY_ASK=/path/to/Joy swift test --filter testConnectsRealClaude: uses the real Claude Code with an empty home folder.
    func testConnectsRealClaude() throws {
        guard let program = ProcessInfo.processInfo.environment["JOY_ASK"] else { throw XCTSkip("not asked") }
        let real = NSHomeDirectory() + "/.local/bin/claude"
        try fm.createDirectory(at: home.appending(path: ".local/bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home.path + "/.local/bin/claude", withDestinationPath: real)
        setenv("HOME", home.path, 1)
        defer { setenv("HOME", NSHomeDirectory(), 1) }
        let connection = AskConnection(program: program, home: home)
        XCTAssertTrue(connection.isPossible); XCTAssertFalse(connection.isOn)
        try connection.set(true)
        XCTAssertTrue(connection.isOn)
        let list = Shell.run(real, ["mcp", "list"], timeout: 60)?.output ?? ""
        // Claude Code only starts servers in folders you trust, so here it just lists Joy.
        XCTAssertTrue(list.contains("joy: \(program) --mcp"), list)
        XCTAssertFalse(AskConnection(program: "/other/Joy", home: home).isOn)
        try connection.set(false)
        XCTAssertFalse(connection.isOn)
    }
}
