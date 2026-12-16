import XCTest
@testable import LauncherCore

final class SettingsTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-settings-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testDefaultsWhenMissingOrBroken() throws {
        let s = LauncherSettings.load(from: dir.appendingPathComponent("none.json"))
        XCTAssertEqual(s.bundles, [BundleRef(path: "~/nativeps5-v2.0")])
        XCTAssertTrue(s.showMissing)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bad = dir.appendingPathComponent("bad.json")
        try "{not json".write(to: bad, atomically: true, encoding: .utf8)
        XCTAssertEqual(LauncherSettings.load(from: bad), LauncherSettings())
    }

    func testRoundTripAndUnknownFieldsIgnored() throws {
        var s = LauncherSettings()
        s.bundles = [BundleRef(path: "~/nativeps5-v2.0"), BundleRef(path: "/Volumes/SSD/nps5", label: "SSD")]
        s.selectedBundle = "/Volumes/SSD/nps5"
        s.showMissing = false
        s.setOverride(GameOverride(game: "~/games/x.pkg", dlc: "off"), bundle: s.bundles[1], title: "PPSA00001")
        let u = dir.appendingPathComponent("settings.json")
        try s.save(to: u)
        XCTAssertEqual(LauncherSettings.load(from: u), s)
        XCTAssertEqual(LauncherSettings.load(from: u).currentBundle.label, "SSD")
        // a newer launcher's file: unknown fields are ignored, known ones still read
        try #"{"schema": 1, "future": {"x": 1}, "showMissing": false, "bundles": [{"path": "/b", "colour": "red"}]}"#.write(to: u, atomically: true, encoding: .utf8)
        let n = LauncherSettings.load(from: u)
        XCTAssertEqual(n.bundles.map(\.path), ["/b"]); XCTAssertFalse(n.showMissing)
        // a wrong type for one field does not lose the others
        try #"{"showMissing": "yes", "bundles": [{"path": "/c"}]}"#.write(to: u, atomically: true, encoding: .utf8)
        XCTAssertEqual(LauncherSettings.load(from: u).bundles.map(\.path), ["/c"])
        XCTAssertTrue(LauncherSettings.load(from: u).showMissing)
    }

    func testOverridesOnlyWhenSet() {
        var s = LauncherSettings()
        let b = s.bundles[0]
        s.setOverride(GameOverride(dlc: "off"), bundle: b, title: "PPSA00001")
        XCTAssertEqual(s.override(bundle: b, title: "PPSA00001").dlc, "off")
        s.setOverride(GameOverride(), bundle: b, title: "PPSA00001")            // back to the default: the key goes
        XCTAssertTrue(s.games.isEmpty)
        s.games["PPSA00002"] = GameOverride(game: "/any")                       // an every-bundle entry applies to each bundle
        XCTAssertEqual(s.override(bundle: BundleRef(path: "/other"), title: "PPSA00002").game, "/any")
        XCTAssertEqual(s.currentBundle, b)                                       // unknown selection: the first
    }

    func testSchemaAgreesWithModel() throws {
        // docs/settings.schema.json is the contract; it and the Swift model must name the same fields (nxnative's test_launcher_settings does the same)
        let schemaURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/settings.schema.json")
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
        let props = Set((o["properties"] as? [String: Any] ?? [:]).keys)
        XCTAssertEqual(props, LauncherSettings.knownKeys)
        let defs = try XCTUnwrap(o["$defs"] as? [String: [String: Any]])
        XCTAssertEqual(Set((defs["game"]?["properties"] as? [String: Any] ?? [:]).keys), LauncherSettings.knownGameKeys)
        XCTAssertEqual(Set((defs["bundle"]?["properties"] as? [String: Any] ?? [:]).keys), LauncherSettings.knownBundleKeys)
        // and what the encoder writes is within the schema
        var s = LauncherSettings(); s.selectedBundle = "x"; s.games["PPSA00001"] = GameOverride(game: "a", dlc: "off", cover: "c", launchMode: "window", launchDisplay: "u", launchDisplayName: "n", launchPercent: 80, launchAsk: true)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        XCTAssertTrue(Set(written.keys).isSubset(of: props))
        let wg = try XCTUnwrap((written["games"] as? [String: [String: Any]])?["PPSA00001"])
        XCTAssertEqual(Set(wg.keys), LauncherSettings.knownGameKeys)   // every game field is written and in the schema
        XCTAssertEqual(o["properties"].flatMap { ($0 as? [String: Any])?["schema"] as? [String: Any] }?["const"] as? Int, LauncherSettings.currentSchema)
    }
}

final class CommandTests: XCTestCase {
    let b = PlayBundle(root: URL(fileURLWithPath: "/Users/x/nativeps5-v2.0"))

    func testPlay() {
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .play), ["/Users/x/nativeps5-v2.0/play", "PPSA00001"])
    }
    func testModes() {
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .buildOnly).last, "--build-only")
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .prepareOnly).last, "--prepare-only")
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .pack).dropFirst(), ["--pack", "PPSA00001"])
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .exportSave).dropFirst(), ["--export-save", "PPSA00001"])
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "x", action: .unpack(URL(fileURLWithPath: "/tmp/p.zip"))).dropFirst(), ["--unpack", "/tmp/p.zip"])
    }
    func testOverrides() {
        let a = CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .play, override: GameOverride(game: "/Volumes/T5/My Game.pkg", dlc: "off"))
        XCTAssertEqual(Array(a.dropFirst()), ["PPSA00001", "--game", "/Volumes/T5/My Game.pkg", "--no-dlc"])
        let d = CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .buildOnly, override: GameOverride(dlc: "/addons"))
        XCTAssertEqual(Array(d.dropFirst()), ["PPSA00001", "--dlc", "/addons", "--build-only"])
        let t = CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .play, override: GameOverride(game: "~/g.pkg"))
        XCTAssertFalse(t.contains { $0.hasPrefix("~") })   // play gets absolute paths
        // pack and export-save take no per-game options
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "PPSA00001", action: .pack, override: GameOverride(game: "/g", dlc: "off")).count, 3)
    }
    func testShellLine() {
        XCTAssertEqual(CommandBuilder.shellLine(["/bin/bash", "/a b/play", "it's"]), "/bin/bash '/a b/play' 'it'\\''s'")
    }
    func testExitMessages() {
        XCTAssertTrue(PlayExit.message(4, action: .play).contains("No game found"))
        XCTAssertTrue(PlayExit.message(86, action: .play).contains("memory guard"))
        XCTAssertTrue(PlayExit.message(6, action: .play).contains("Another ./play"))
        XCTAssertTrue(PlayExit.message(42, action: .play).contains("42"))
        XCTAssertFalse(PlayExit.isFailure(0)); XCTAssertFalse(PlayExit.isFailure(130)); XCTAssertTrue(PlayExit.isFailure(7))
    }
}

final class ProgressTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testFirstStartSequence() {
        var p = ProgressParser(start: t0)
        XCTAssertEqual(p.phase, .starting)
        p.feed("play: note: this Mac has 16 GB of memory\n=== First start: translating your game on this Mac (15-40 minutes; ...). Ctrl+C stops it. ===\n", now: t0)
        XCTAssertEqual(p.phase, .translating)
        // run_bg's carriage-return status line, arriving in pieces
        p.feed("\r[   5s] [ps4-recomp] [ 12/2400] lift", now: t0)
        p.feed(" module\r[  10s] [ps4-recomp] [ 600/2400] compile", now: t0)
        XCTAssertEqual(p.lastLine, "[ps4-recomp] [ 600/2400] compile")
        XCTAssertEqual(p.toolSeconds, 10)
        XCTAssertEqual(p.fraction ?? -1, 0.25, accuracy: 0.001)
        XCTAssertEqual(p.summary(now: t0.addingTimeInterval(12 * 60 + 5)), "Translating… 25 % 12 min")
        p.feed("\ntranslated in 1534 s\n=== Preparing the shader cache (first start only, 10-20 minutes). Ctrl+C stops it. ===\n", now: t0.addingTimeInterval(1600))
        XCTAssertEqual(p.phase, .preparing)
        XCTAssertNil(p.fraction)                     // a new phase starts its own count
        p.feed("\r[  30s] prepare: pass 1 41%", now: t0.addingTimeInterval(1630))
        XCTAssertEqual(p.fraction ?? -1, 0.41, accuracy: 0.001)
        XCTAssertEqual(p.summary(now: t0.addingTimeInterval(1630)), "Compiling shaders… 41 % under a minute")
        p.feed("\n=== Starting ASTRO-like. The warm-up window closes by itself - that is not a crash. ===\n", now: t0.addingTimeInterval(2000))
        XCTAssertEqual(p.phase, .playing)
        XCTAssertEqual(p.summary(), "Playing")
        XCTAssertTrue(p.lastLine.hasPrefix("Starting ASTRO-like."))
    }

    func testUnknownWordingFallsBackToTheLine() {
        var p = ProgressParser(start: t0)
        p.feed("something new the tool says\n", now: t0)
        XCTAssertEqual(p.phase, .starting)
        XCTAssertEqual(p.lastLine, "something new the tool says")
        XCTAssertNil(p.fraction)
    }

    func testCountersNotTakenFromDatesOrBadRatios() {
        XCTAssertNil(ProgressParser.fraction(in: "save of 2026-12-16"))
        XCTAssertNil(ProgressParser.fraction(in: "ratio 9/3"))
        XCTAssertEqual(ProgressParser.fraction(in: "[3/4]") ?? -1, 0.75, accuracy: 0.0001)
        XCTAssertEqual(ProgressParser.fraction(in: "done 100%") ?? -1, 1, accuracy: 0.0001)
    }

    func testPackAndExportPhases() {
        var p = ProgressParser(start: t0)
        p.feed("packing Game (PPSA00001) -> /x/out/packs/nps5-pack-PPSA00001.zip\n", now: t0)
        XCTAssertEqual(p.phase, .packing)
        var e = ProgressParser(start: t0)
        e.feed("exported: /x/out/PPSA00001-save.zip   (on the laptop: ...)\n", now: t0)
        XCTAssertEqual(e.phase, .exporting)
    }
}

final class RunnerTests: XCTestCase {
    func testOwnProcessGroupLogAndExitCode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-runner-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("T.log")
        let done = expectation(description: "exit")
        var code: Int32 = -1
        let p = try PlayProcess(executable: "/bin/sh", args: ["-c", "echo out; echo err >&2; ps -o pgid= -p $$ | tr -d ' '; pwd; exit 7"], cwd: dir.deletingLastPathComponent(),
                                log: log, header: "# header") { code = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(code, 7)
        let text = try String(contentsOf: log, encoding: .utf8)
        let lines = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "# header")
        XCTAssertTrue(lines.contains("out")); XCTAssertTrue(lines.contains("err"))
        XCTAssertTrue(lines.contains(String(p.pid)), "the child leads its own process group")
        XCTAssertNotEqual(String(getpgrp()), String(p.pid))
        // the next run keeps this one as .prev.log
        let again = expectation(description: "again")
        _ = try PlayProcess(executable: "/bin/sh", args: ["-c", "true"], cwd: dir, log: log) { _ in again.fulfill() }
        wait(for: [again], timeout: 10)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("T.prev.log").path))
    }

    func testStopReachesTheWholeGroup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-runner-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let done = expectation(description: "stopped")
        var code: Int32 = -1
        // a parent with a trap (as play has) and a child in the same group
        let p = try PlayProcess(executable: "/bin/bash", args: ["-c", "trap 'echo trapped; exit 130' TERM; sleep 30 & wait"], cwd: dir.deletingLastPathComponent(),
                                log: dir.appendingPathComponent("S.log")) { code = $0; done.fulfill() }
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(p.running)
        p.stop(grace: 5)
        wait(for: [done], timeout: 10)
        XCTAssertEqual(code, 130)
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("S.log"), encoding: .utf8).contains("trapped"))
    }

    func testReadTail() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-tail-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: u) }
        try "abc".write(to: u, atomically: true, encoding: .utf8)
        let (t1, o1) = PlayProcess.readTail(u, from: 0)
        XCTAssertEqual(t1, "abc"); XCTAssertEqual(o1, 3)
        let h = try FileHandle(forWritingTo: u); h.seekToEndOfFile(); h.write(Data("def".utf8)); try h.close()
        let (t2, o2) = PlayProcess.readTail(u, from: o1)
        XCTAssertEqual(t2, "def"); XCTAssertEqual(o2, 6)
        XCTAssertEqual(PlayProcess.readTail(u, from: 6).0, "")
    }
}

final class RunRequestTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(RunRequest.parse(["x", "--run", "SPARTA"]), RunRequest(titleID: "SPARTA", action: .play, bundle: nil, stopAfter: nil))
        let r = RunRequest.parse(["x", "--run", "SPARTA", "--action", "build", "--bundle", "/b", "--stop-after", "12.5"])
        XCTAssertEqual(r?.action, .buildOnly); XCTAssertEqual(r?.bundle, "/b"); XCTAssertEqual(r?.stopAfter, 12.5)
        XCTAssertEqual(RunRequest.parse(["--run", "A", "--action", "prepare"])?.action, .prepareOnly)
    }
    func testParseRejects() {
        XCTAssertNil(RunRequest.parse(["--list"]))
        XCTAssertNil(RunRequest.parse(["--run"]))
        XCTAssertNil(RunRequest.parse(["--run", "--action", "play"]))
        XCTAssertNil(RunRequest.parse(["--run", "A", "--action", "nuke"]))
        XCTAssertNil(RunRequest.parse(["--run", "A", "--stop-after", "soon"]))
    }
}

final class NoticeTests: XCTestCase {
    func testWarmUpNoticeSaysNotACrash() {
        XCTAssertTrue(Notices.warmUp.contains("not a crash"))
        XCTAssertTrue(PlayAction.play.startsGame); XCTAssertFalse(PlayAction.buildOnly.startsGame)
    }
    func testExitMessages() {
        XCTAssertEqual(PlayExit.message(0, action: .play), "The game ended normally.")
        XCTAssertTrue(PlayExit.message(143, action: .play).hasPrefix("Stopped."))
        XCTAssertFalse(PlayExit.isFailure(143))
    }
}
