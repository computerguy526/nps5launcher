import XCTest
@testable import LauncherCore

final class MacAppsTests: XCTestCase {
    let okLine = #"{"ok":true,"app":"/Apps/Example Game.app","title":"PPSA00001","name":"Example Game","runtime":"keel","libs":{"keel_gpu":"aaaaaaaaaaaa","libnps5_gpu":"bbbbbbbbbbbb"},"profile_sha":"cccccccccccc","warnings":["a note","another"]}"#
    func refusal(_ code: String) -> String { #"{"ok":false,"title":"PPSA00001","error":"\#(code)","message":"plain words for \#(code)"}"# }

    // MARK: JSON parse

    func testParseSuccessTakesLastJSONLineAmongProgressNoise() {
        let log = "# header\nprogress 10%\n\r\(okLine)\n"
        guard case .made(let app, let w) = AppMaker.parse(log, exit: 0, bundle: "~/b", title: "PPSA00001", now: Date(timeIntervalSince1970: 5)) else { return XCTFail("not made") }
        XCTAssertEqual(app.path, "/Apps/Example Game.app"); XCTAssertEqual(app.name, "Example Game"); XCTAssertEqual(app.runtime, "keel")
        XCTAssertEqual(app.keelGpu, "aaaaaaaaaaaa"); XCTAssertEqual(app.libnps5Gpu, "bbbbbbbbbbbb"); XCTAssertEqual(app.profileSha, "cccccccccccc")
        XCTAssertEqual(app.bundle, "~/b"); XCTAssertEqual(w, ["a note", "another"]); XCTAssertEqual(app.made, Date(timeIntervalSince1970: 5))
    }
    func testParseEveryRefusalCode() {
        let codes: [(String, AppRefusal)] = [("not_built", .notBuilt), ("not_prepared", .notPrepared), ("no_overlay", .noOverlay), ("game_missing", .gameMissing), ("env_cap", .envCap), ("sign_failed", .signFailed)]
        for (c, want) in codes {
            XCTAssertEqual(AppMaker.parse("noise\n" + refusal(c), exit: 1, bundle: "b", title: "PPSA00001"), .refused(want, message: "plain words for \(c)"), c)
        }
        XCTAssertEqual(codes.count + 1, AppRefusal.allCases.count)    // + .other
    }
    func testUnknownCodeIsOtherButKeepsTheMessage() {
        XCTAssertEqual(AppMaker.parse(refusal("brand_new"), exit: 1, bundle: "b", title: "t"), .refused(.other, message: "plain words for brand_new"))
    }
    func testOkWithNonZeroExitIsNotSuccess() {
        if case .made = AppMaker.parse(okLine, exit: 1, bundle: "b", title: "t") { XCTFail("exit 1 must not count as made") }
    }
    func testNoJSONAndGarbageAreUnreadable() {
        for t in ["", "just text\nmore", "{not json", #"{"no_ok_field":1}"#] {
            guard case .unreadable(let m) = AppMaker.parse(t, exit: 0, bundle: "b", title: "t") else { return XCTFail("\(t) should be unreadable") }
            XCTAssertFalse(m.isEmpty)
        }
    }
    func testOkWithoutAppPathIsUnreadable() {
        if case .unreadable = AppMaker.parse(#"{"ok":true,"title":"t"}"#, exit: 0, bundle: "b", title: "t") {} else { XCTFail() }
    }

    // MARK: call + environment

    func testArgumentsAndEnvironment() throws {
        let f = try FixtureBundle()
        let a = AppMaker.arguments(bundle: f.bundle, title: "PPSA00001", game: URL(fileURLWithPath: "/g/Game.pkg"))
        XCTAssertEqual(Array(a.dropFirst()), ["/g/Game.pkg", "--title", "PPSA00001", "--json"])
        XCTAssertTrue(a[0].hasSuffix("nativeps5/tools/pack_standalone_app.py"))
        XCTAssertEqual(AppMaker.arguments(bundle: f.bundle, title: "t", game: URL(fileURLWithPath: "/g"), to: URL(fileURLWithPath: "/out")).suffix(2), ["--to", "/out"])
        let e = AppMaker.environment(bundle: f.bundle, base: ["HOME": "/h", "NPS5_SECRET": "x", "KYTY_X": "1", "PATH": "/evil"])
        XCTAssertEqual(e["HOME"], "/h"); XCTAssertNil(e["NPS5_SECRET"]); XCTAssertNil(e["KYTY_X"])
        XCTAssertEqual(e["NPS5_ROOT"], AppMaker.effectiveRoot(f.bundle))
        XCTAssertTrue(e["PATH"]!.hasPrefix("\(e["NPS5_ROOT"]!)/bin:\(e["NPS5_ROOT"]!)/ps5recomp/bin:/usr/bin"))
    }
    func testEffectiveRootUsesTheLinkOnlyWhenItPointsHere() throws {
        let f = try FixtureBundle(); let tmp = f.root.deletingLastPathComponent()
        let good = tmp.appendingPathComponent("link-good").path, bad = tmp.appendingPathComponent("link-bad").path
        try FileManager.default.createSymbolicLink(atPath: good, withDestinationPath: f.root.path)
        try FileManager.default.createSymbolicLink(atPath: bad, withDestinationPath: tmp.appendingPathComponent("Volumes").path)
        XCTAssertEqual(AppMaker.effectiveRoot(f.bundle, link: good), good)
        XCTAssertEqual(AppMaker.effectiveRoot(f.bundle, link: bad), f.bundle.root.path)
        XCTAssertEqual(AppMaker.effectiveRoot(f.bundle, link: tmp.appendingPathComponent("none").path), f.bundle.root.path)
    }
    func testButtonDisabledReasons() {
        func r(_ built: Bool = true, _ s: ShaderCache = .prepared, game: Bool = true, engine: Bool = true, busy: Bool = false) -> String? {
            AppMaker.disabledReason(built: built, shaders: s, hasGame: game, hasEngine: engine, busy: busy)
        }
        XCTAssertNil(r())
        XCTAssertNotNil(r(false)); XCTAssertNotNil(r(true, .notPrepared)); XCTAssertNotNil(r(true, .unknown))
        XCTAssertNotNil(r(game: false)); XCTAssertNotNil(r(engine: false)); XCTAssertNotNil(r(busy: true))
        XCTAssertTrue(r(false)!.lowercased().contains("build")); XCTAssertTrue(r(true, .notPrepared)!.contains("Prepare"))
    }

    // MARK: stale logic

    func app(_ k: String? = "aaaaaaaaaaaa", _ n: String? = "bbbbbbbbbbbb", _ p: String? = "cccccccccccc") -> MadeApp {
        MadeApp(title: "PPSA00001", name: "Example Game", path: "/Apps/x.app", bundle: "~/b", keelGpu: k, libnps5Gpu: n, profileSha: p)
    }
    func testCurrentWhenAllMatch() {
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint(keelGpu: "aaaaaaaaaaaa", libnps5Gpu: "bbbbbbbbbbbb", profileSha: "cccccccccccc")), .current)
    }
    func testEachDifferenceMakesItStale() {
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint(keelGpu: "x", libnps5Gpu: "bbbbbbbbbbbb", profileSha: "cccccccccccc")).reasons.count, 1)
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint(keelGpu: "aaaaaaaaaaaa", libnps5Gpu: "x", profileSha: "cccccccccccc")).reasons.count, 1)
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint(keelGpu: "aaaaaaaaaaaa", libnps5Gpu: "bbbbbbbbbbbb", profileSha: "x")).reasons.count, 1)
        XCTAssertTrue(app().staleness(against: RuntimeFingerprint(keelGpu: "x", libnps5Gpu: "y", profileSha: "z")).needsRebuild)
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint(keelGpu: "x", libnps5Gpu: "y", profileSha: "z")).reasons.count, 3)
    }
    func testUnknownSidesNeverMakeItStale() {
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint()), .unknown)
        XCTAssertEqual(app(nil, nil, nil).staleness(against: RuntimeFingerprint(keelGpu: "x", libnps5Gpu: "y", profileSha: "z")), .unknown)
        XCTAssertEqual(app().staleness(against: RuntimeFingerprint(keelGpu: "aaaaaaaaaaaa")), .current)      // one side known and equal
        XCTAssertFalse(app().staleness(against: RuntimeFingerprint(keelGpu: nil, libnps5Gpu: "bbbbbbbbbbbb", profileSha: nil)).needsRebuild)
    }
    let fingerprint = #"{"ok":true,"title":"PPSA00001","runtime":"keel","libs":{"keel_gpu":"aaaaaaaaaaaa","libnps5_gpu":"bbbbbbbbbbbb"},"profile_sha":"cccccccccccc"}"#
    func testFingerprintParse() {
        let log = #"{"ok":true,"profile_sha":"old"}"# + "\nprogress\n" + fingerprint + "\ndone"
        XCTAssertEqual(RuntimeFingerprint.parse(log), RuntimeFingerprint(keelGpu: "aaaaaaaaaaaa", libnps5Gpu: "bbbbbbbbbbbb", profileSha: "cccccccccccc"))
        XCTAssertNil(RuntimeFingerprint.parse(log + "\n" + refusal("not_built")))
        XCTAssertNil(RuntimeFingerprint.parse("noise"))
    }
    func testFingerprintFromEngine() throws {
        let f = try FixtureBundle(), a = app()
        let engine = try f.write("nativeps5/tools/pack_standalone_app.py", "")
        func probe(_ output: String) -> RuntimeFingerprint {
            RuntimeFingerprint.fromEngine(bundle: f.bundle, title: a.title) { args, env, cwd in
                XCTAssertEqual(args, [engine.path, "--fingerprint", "--json", "--title", a.title])
                XCTAssertEqual(env, AppMaker.environment(bundle: f.bundle)); XCTAssertEqual(cwd, f.bundle.root)
                return (0, output)
            }
        }
        XCTAssertEqual(a.staleness(against: probe(fingerprint)), .current)
        let changed = probe(fingerprint.replacingOccurrences(of: "cccccccccccc", with: "dddddddddddd"))
        XCTAssertEqual(a.staleness(against: changed), .stale(["the game's settings changed"]))
    }
    func testFingerprintFailuresAreUnknown() throws {
        let f = try FixtureBundle(), a = app()
        XCTAssertEqual(RuntimeFingerprint.fromEngine(bundle: f.bundle, title: a.title) { _, _, _ in XCTFail("missing engine"); return nil }, RuntimeFingerprint())
        try f.write("nativeps5/tools/pack_standalone_app.py", "")
        let replies: [(Int32, String)?] = [nil, (2, "unknown flag"), (1, fingerprint), (0, "garbage"), (0, refusal("not_built"))]
        for reply in replies {
            let fp = RuntimeFingerprint.fromEngine(bundle: f.bundle, title: a.title) { _, _, _ in reply }
            XCTAssertEqual(fp, RuntimeFingerprint()); XCTAssertEqual(a.staleness(against: fp), .unknown)
            XCTAssertFalse(a.staleness(against: fp).needsRebuild)
        }
    }

    // MARK: settings

    func testSettingsRememberReplaceAndRoundTrip() throws {
        var s = LauncherSettings(); let ref = s.currentBundle
        var a = app(); a.bundle = ref.path
        s.remember(a); s.remember(a)
        XCTAssertEqual(s.madeApps.count, 1)
        var b = a; b.keelGpu = "new"; s.remember(b)
        XCTAssertEqual(s.madeApps.count, 1); XCTAssertEqual(s.madeApp(bundle: ref, title: "PPSA00001")?.keelGpu, "new")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ma-\(UUID().uuidString)/settings.json")
        try s.save(to: url)
        XCTAssertEqual(LauncherSettings.load(from: url).madeApps, s.madeApps)
        s.forget(app: b.id); XCTAssertTrue(s.madeApps.isEmpty)
    }
    func testOldSettingsWithoutMadeAppsStillLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ma-\(UUID().uuidString).json")
        try #"{"schema":1,"bundles":[{"path":"~/x"}]}"#.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(LauncherSettings.load(from: url).madeApps, [])
    }
    func testSettingsKeysMatchSchemaDoc() throws {
        XCTAssertTrue(LauncherSettings.knownKeys.contains("madeApps"))
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/settings.schema.json")
        let j = try JSONSerialization.jsonObject(with: Data(contentsOf: doc)) as! [String: Any]
        let item = (((j["properties"] as! [String: Any])["madeApps"] as! [String: Any])["items"] as! [String: Any])["properties"] as! [String: Any]
        XCTAssertEqual(Set(item.keys), MadeApp.knownKeys)
    }

    // MARK: Check my Mac

    func makeApp(_ f: FixtureBundle, name: String = "Example Game.app", launchEnv: String?) throws -> MadeApp {
        let dir = f.root.deletingLastPathComponent().appendingPathComponent("Apps/\(name)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        if let e = launchEnv { try e.write(to: dir.appendingPathComponent("Contents/Resources/launch.env"), atomically: true, encoding: .utf8) }
        return MadeApp(title: "PPSA00001", name: "Example Game", path: dir.path, bundle: f.root.path)
    }
    func testGamePathsFromLaunchEnv() {
        XCTAssertEqual(AppCheck.gamePaths(launchEnv: "A=1\nPS4_APP_DIR='/g/app0'\nNPS5_PKG=\"/g/x y.pkg\"\nNPS5_GAME=/g/z\n"), ["/g/app0", "/g/x y.pkg", "/g/z"])
        XCTAssertEqual(AppCheck.gamePaths(launchEnv: "OTHER=/x\nNPS5_PKG=\n"), [])
    }
    func testLaunchEnvRoots() throws {
        let f = try FixtureBundle()
        for (key, root) in [("PS4_APP_DIR", "${SUPPORT}"), ("NPS5_APP0_DIR", "${CONTENTS}")] {
            let a = try makeApp(f, launchEnv: "\(key)=\"\(root)/game/Example Game/app0\"\n")
            let base = root == "${SUPPORT}" ? f.root.appendingPathComponent(a.title) : URL(fileURLWithPath: a.path).appendingPathComponent("Contents")
            try f.fm.createDirectory(at: base.appendingPathComponent("game/Example Game/app0"), withIntermediateDirectories: true)
            let r = AppCheck.check(a, fingerprint: nil, supportRoot: f.root) { _ in true }
            XCTAssertEqual(r.gameFound, true); XCTAssertNil(r.gameNote)
        }
    }
    let movedNote = "The game files are not where the app first saw them; the app will find them when it starts."
    func testMovedPackage() throws {
        let f = try FixtureBundle(), a = try makeApp(f, launchEnv: "NPS5_PKG=\(f.root.path)/old.pkg")
        func check() -> AppCheck { AppCheck.check(a, fingerprint: nil, supportRoot: f.root) { _ in true } }
        XCTAssertEqual(check().gameFound, false); XCTAssertNil(check().gameNote)
        let pkg = try f.write("games/new.pkg", "short")
        try f.write("\(a.title)/game.json", #"{"format":"nps5appgame/1","kind":"package","title":"\#(a.title)","path":"\#(pkg.path)","size":6}"#)
        XCTAssertEqual(check().gameFound, false); XCTAssertNil(check().gameNote)
        try f.write("games/new.pkg", "longer")
        XCTAssertTrue(check().ok); XCTAssertEqual(check().gameFound, true); XCTAssertEqual(check().gameNote, movedNote)
        try f.write("old.pkg", "longer")
        XCTAssertEqual(check().gameFound, true); XCTAssertNil(check().gameNote)
    }
    func testPackageIdentity() throws {
        let f = try FixtureBundle(), a = try makeApp(f, launchEnv: "NPS5_APP0_DIR=${SUPPORT}/game/Example/app0")
        let identity = URL(fileURLWithPath: a.path).appendingPathComponent("Contents/Resources/game-identity.json")
        let pkg = try f.write("games/Example.pkg", "abc")
        try #"{"format":"nps5app/1","kind":"package","title":"\#(a.title)","pkg":"\#(pkg.path)","size":3}"#.write(to: identity, atomically: true, encoding: .utf8)
        func check() -> AppCheck { AppCheck.check(a, fingerprint: nil, supportRoot: f.root) { _ in true } }
        XCTAssertEqual(check().gameNote, movedNote)
        try f.write("games/Example.pkg", "abcd")
        try f.write("\(a.title)/game.json", #"{"format":"nps5appgame/1","kind":"package","path":"\#(pkg.path)","size":4}"#)
        XCTAssertEqual(check().gameFound, false); XCTAssertNil(check().gameNote)
    }
    func testFolderIdentity() throws {
        let f = try FixtureBundle(), a = try makeApp(f, launchEnv: "NPS5_APP0_DIR=${SUPPORT}/game/Example/app0")
        let identity = URL(fileURLWithPath: a.path).appendingPathComponent("Contents/Resources/game-identity.json")
        try #"{"format":"nps5app/1","kind":"folder","title":"\#(a.title)","path":"\#(f.root.path)/games/dump"}"#.write(to: identity, atomically: true, encoding: .utf8)
        func check() -> AppCheck { AppCheck.check(a, fingerprint: nil, supportRoot: f.root) { _ in true } }
        XCTAssertEqual(check().gameFound, false)
        try f.mkdir("games/dump")
        XCTAssertEqual(check().gameNote, movedNote)
        try f.dump("games/dump", titleID: "PPSA99999")
        XCTAssertEqual(check().gameFound, false)
        try f.dump("games/dump", titleID: a.title)
        XCTAssertEqual(check().gameFound, true); XCTAssertEqual(check().gameNote, movedNote)
    }
    func testAppCheckStates() throws {
        let f = try FixtureBundle(); let game = f.root.appendingPathComponent("games/Game.pkg"); try "x".write(to: game, atomically: true, encoding: .utf8)
        let good = try makeApp(f, launchEnv: "NPS5_PKG=\(game.path)\n")
        let r = AppCheck.check(good, fingerprint: nil, supportRoot: f.root, verifySignature: { _ in true })
        XCTAssertTrue(r.present); XCTAssertEqual(r.signatureOK, true); XCTAssertEqual(r.gameFound, true); XCTAssertTrue(r.ok)
        XCTAssertFalse(AppCheck.check(good, fingerprint: nil, supportRoot: f.root, verifySignature: { _ in false }).ok)
        let lost = try makeApp(f, name: "Lost.app", launchEnv: "NPS5_PKG=/nowhere/Game.pkg\n")
        XCTAssertEqual(AppCheck.check(lost, fingerprint: nil, supportRoot: f.root, verifySignature: { _ in true }).gameFound, false)
        XCTAssertFalse(AppCheck.check(lost, fingerprint: nil, supportRoot: f.root, verifySignature: { _ in true }).ok)
        let bare = try makeApp(f, name: "Bare.app", launchEnv: nil)
        XCTAssertNil(AppCheck.check(bare, fingerprint: nil, supportRoot: f.root, verifySignature: { _ in true }).gameFound)
        var gone = good; gone.path = "/nowhere/x.app"
        let g = AppCheck.check(gone, fingerprint: nil, supportRoot: f.root, verifySignature: { _ in true })
        XCTAssertFalse(g.present); XCTAssertFalse(g.ok)
    }
    func testDoctorHasALinePerMadeApp() throws {
        let f = try FixtureBundle(); let game = f.root.appendingPathComponent("games/Game.pkg"); try "x".write(to: game, atomically: true, encoding: .utf8)
        var a = try makeApp(f, launchEnv: "NPS5_PKG=\(game.path)\n")
        try f.write("nativeps5/games/PPSA00001/game.tsv", "name\tExample Game\n")
        let home = f.root.deletingLastPathComponent().appendingPathComponent("home"); try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        func report(_ apps: [MadeApp], sig: Bool = true) -> DoctorReport {
            var c = DoctorContext(home: home, env: ["NPS5_DOCTOR_ARCH": "arm64", "NPS5_DOCTOR_MACOS": "15.0", "NPS5_DOCTOR_FREE_GB": "200"], bundles: [f.root], volumes: f.volumes, madeApps: apps, verifySignature: { _ in sig })
            c.env["NPS5_BREW_PREFIX"] = home.path
            return Doctor.check(c)
        }
        func line(_ r: DoctorReport) -> DoctorItem? { r.items.first { $0.id == "app-PPSA00001" } }
        XCTAssertNil(line(report([])))
        XCTAssertEqual(line(report([a]))?.status, .ok)
        XCTAssertEqual(line(report([a], sig: false))?.status, .problem)
        var gone = a; gone.path = "/nowhere/x.app"; XCTAssertEqual(line(report([gone]))?.status, .problem)
        try f.write("nativeps5/tools/pack_standalone_app.py", "print('\(fingerprint)')")
        a.profileSha = "stale-sha"; XCTAssertEqual(line(report([a]))?.status, .warn)
        XCTAssertTrue(line(report([a]))!.detail.contains("Rebuild app"))
        let moved = try makeApp(f, name: "Moved.app", launchEnv: "NPS5_PKG=\(f.root.path)/old.pkg")
        let support = home.appendingPathComponent("Library/Application Support/nativeps5/\(a.title)")
        try f.fm.createDirectory(at: support, withIntermediateDirectories: true)
        try #"{"format":"nps5appgame/1","kind":"package","path":"\#(game.path)","size":1}"#.write(to: support.appendingPathComponent("game.json"), atomically: true, encoding: .utf8)
        let item = try XCTUnwrap(line(report([moved])))
        XCTAssertEqual(item.status, .ok); XCTAssertTrue(item.detail.contains(movedNote))
        try f.fm.removeItem(at: game)
        XCTAssertEqual(line(report([try makeApp(f, name: "B.app", launchEnv: "NPS5_PKG=\(game.path)\n")]))?.status, .warn)
    }
}
