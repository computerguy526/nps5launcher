import XCTest
@testable import LauncherCore

final class DiscoveryTests: XCTestCase {
    func testProfilesNeedANameAndAnID() throws {
        let f = try FixtureBundle()
        try f.profile("PPSA00001", name: "Alpha Quest")
        try f.profile("PPSA00002", name: nil)               // no name row: not listed (play --list skips it too)
        try f.profile("PPSA00003", name: "Beta Run")
        try f.write("nativeps5/games/README.md", "x")
        try f.write("nativeps5/games/schema.tsv", "x")
        XCTAssertTrue(f.bundle.exists)
        let p = f.bundle.profiles()
        XCTAssertEqual(p.map(\.id), ["PPSA00001", "PPSA00003"])
        XCTAssertEqual(p.map(\.name), ["Alpha Quest", "Beta Run"])
    }

    func testNotABundle() {
        let b = PlayBundle(root: URL(fileURLWithPath: "/nonexistent/nps5"))
        XCTAssertFalse(b.exists)
        XCTAssertEqual(b.profiles().count, 0)
    }

    func testGameByNameInPlayOrder() throws {
        let f = try FixtureBundle()
        try f.pkg("EP0000-PPSA00001_00-SYNTH.pkg")
        try f.dump("games/PPSA00002", titleID: "PPSA00002")
        try f.dump("games/My PPSA00003 dump", titleID: "PPSA00003")
        try f.pkg("DLC-PPSA00004.pkg")                         // games/DLC* never counts as the game
        XCTAssertEqual(f.bundle.findGame("PPSA00001", volumes: f.volumes)?.url.lastPathComponent, "EP0000-PPSA00001_00-SYNTH.pkg")
        XCTAssertEqual(f.bundle.findGame("PPSA00002", volumes: f.volumes)?.url.lastPathComponent, "PPSA00002")
        XCTAssertEqual(f.bundle.findGame("PPSA00003", volumes: f.volumes)?.url.lastPathComponent, "My PPSA00003 dump")
        XCTAssertNil(f.bundle.findGame("PPSA00004", volumes: f.volumes))
    }

    func testGameByItsOwnData() throws {
        let f = try FixtureBundle()
        try f.pkg("game.pkg", contentID: "EP9999-PPSA00007_00-SYNTHETIC0000000")
        try f.dump("games/somefolder", titleID: "PPSA00008")
        XCTAssertEqual(PlayBundle.pkgTitleID(f.root.appendingPathComponent("games/game.pkg")), "PPSA00007")
        XCTAssertEqual(f.bundle.findGame("PPSA00007", volumes: f.volumes)?.url.lastPathComponent, "game.pkg")
        XCTAssertEqual(f.bundle.findGame("PPSA00008", volumes: f.volumes)?.url.lastPathComponent, "somefolder")
        XCTAssertNil(f.bundle.findGame("PPSA00009", volumes: f.volumes))
    }

    func testDumpLocationOnADrive() throws {
        let f = try FixtureBundle()
        try f.write("games/dump-location.txt", "PPSA00005 dumps/five\ndumps/six\r\n")
        let five = f.volumes.appendingPathComponent("T5/dumps/five"), six = f.volumes.appendingPathComponent("Other/dumps/six")
        for (u, id) in [(five, "PPSA00005"), (six, "PPSA00006")] {
            try FileManager.default.createDirectory(at: u.appendingPathComponent("sce_sys"), withIntermediateDirectories: true)
            try "{\"titleId\": \"\(id)\"}".write(to: u.appendingPathComponent("sce_sys/param.json"), atomically: true, encoding: .utf8)
        }
        let r5 = f.bundle.findGame("PPSA00005", volumes: f.volumes)
        XCTAssertEqual(r5?.url.path, five.path); XCTAssertEqual(r5?.onDrive, true)
        XCTAssertEqual(f.bundle.findGame("PPSA00006", volumes: f.volumes)?.url.path, six.path)   // bare line, the dump says it is 6
        XCTAssertNil(f.bundle.findGame("PPSA00004", volumes: f.volumes))                         // the bare line's dump is another title
    }

    func testStates() throws {
        let f = try FixtureBundle()
        try f.profile("PPSA00001", name: "Missing")
        try f.profile("PPSA00002", name: "Fresh")
        try f.profile("PPSA00003", name: "Built")
        try f.profile("PPSA00004", name: "Half built")
        try f.profile("PPSA00005", name: "No exec")
        for id in ["PPSA00002", "PPSA00003", "PPSA00004", "PPSA00005"] { try f.pkg("\(id).pkg") }
        try f.builtApp("PPSA00003", name: "Built")
        try f.builtApp("PPSA00004", name: "Half built", marker: false)           // interrupted build: no marker
        try f.builtApp("PPSA00005", name: "No exec", executable: false)
        let t = Dictionary(uniqueKeysWithValues: f.bundle.titles(volumes: f.volumes).map { ($0.id, $0) })
        XCTAssertEqual(t["PPSA00001"]?.state, .notInstalled)
        XCTAssertEqual(t["PPSA00002"]?.state, .needsFirstStart)
        XCTAssertEqual(t["PPSA00003"]?.state, .ready)
        XCTAssertEqual(t["PPSA00003"]?.appURL?.lastPathComponent, "Built.app")
        XCTAssertEqual(t["PPSA00004"]?.state, .needsFirstStart)
        XCTAssertEqual(t["PPSA00005"]?.state, .needsFirstStart)
        var built = t["PPSA00003"]!
        built.shaders = .notPrepared; XCTAssertEqual(built.state, .needsShaders)
        built.shaders = .prepared; XCTAssertEqual(built.state, .ready)
    }

    func testAppFoundByBundleIDNotFolderName() throws {
        let f = try FixtureBundle()
        try f.builtApp("PPSA00010", name: "Some Other Name")
        try f.builtApp("PPSA00011", name: "PPSA00010")    // a folder named like the ID but with another bundle id
        XCTAssertEqual(f.bundle.findApp("PPSA00010")?.lastPathComponent, "Some Other Name.app")
    }

    func testSaveAndLastPlayed() throws {
        let f = try FixtureBundle()
        try f.profile("PPSA00001", name: "Saved")
        try f.mkdir("scratch/userdata/PPSA00001/user")
        XCTAssertFalse(f.bundle.hasSave("PPSA00001"))                     // an empty folder is no save
        try f.write("scratch/userdata/PPSA00001/user/savedata0/sce_sdmemory", "x")
        XCTAssertTrue(f.bundle.hasSave("PPSA00001"))
        try f.mkdir("saves/PPSA00001/save")
        XCTAssertTrue(f.bundle.hasBundleSave("PPSA00001"))
        XCTAssertNil(f.bundle.lastPlayed("PPSA00001"))
        try f.mkdir("scratch/runs/PPSA00001/m5test_1216_100000")           // a test run is not "played"
        XCTAssertNil(f.bundle.lastPlayed("PPSA00001"))
        try f.mkdir("scratch/runs/PPSA00001/release_play_m5_1216_100000")
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        try f.mkdir("scratch/runs/PPSA00001/release_play_m5_1101_100000")
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: f.root.appendingPathComponent("scratch/runs/PPSA00001/release_play_m5_1101_100000").path)
        let lp = try XCTUnwrap(f.bundle.lastPlayed("PPSA00001"))
        XCTAssertGreaterThan(lp, old)
    }

    func testOverrideLocationWins() throws {
        let f = try FixtureBundle()
        try f.profile("PPSA00001", name: "Moved")
        let elsewhere = f.root.deletingLastPathComponent().appendingPathComponent("elsewhere.pkg")
        try Data([1, 2, 3]).write(to: elsewhere)
        let t = f.bundle.title("PPSA00001", name: "Moved", override: GameOverride(game: elsewhere.path), volumes: f.volumes)
        XCTAssertEqual(t.gameLocation?.path, elsewhere.path); XCTAssertTrue(t.gameFromOverride)
        let gone = f.bundle.title("PPSA00001", name: "Moved", override: GameOverride(game: "/nonexistent.pkg"), volumes: f.volumes)
        XCTAssertNil(gone.gameLocation)
    }

    func testBusyLock() throws {
        let f = try FixtureBundle()
        XCTAssertNil(f.bundle.busyPID())
        try f.write("scratch/.play.lock/owner", "\(getpid()) Mon Dec 16 10:00:00 2026\n")
        XCTAssertEqual(f.bundle.busyPID(), getpid())
        try f.write("scratch/.play.lock/owner", "999999 gone\n")
        XCTAssertNil(f.bundle.busyPID())
    }

    func testCapabilitiesFromHelp() {
        let old = PlayCapabilities(helpText: "./play GAME [--game PATH]\n./play --export-save GAME\n--dlc FOLDER | --no-dlc")
        XCTAssertFalse(old.pack); XCTAssertTrue(old.exportSave); XCTAssertTrue(old.dlc)
        let new = PlayCapabilities(helpText: "./play --pack GAME|ALL [--to DIR]\n./play --unpack FILE.zip")
        XCTAssertTrue(new.pack); XCTAssertTrue(new.unpack)
    }

    func testArtFromDumpAndCache() throws {
        let f = try FixtureBundle()
        try f.dump("games/PPSA00001", titleID: "PPSA00001")
        try f.write("games/PPSA00001/sce_sys/icon0.png", "front-v1")
        try f.write("scratch/game/PPSA00001-stem/app0/sce_sys/pic1.png", "backdrop")
        let t = f.bundle.title("PPSA00001", name: "Art", volumes: f.volumes)
        let found = ArtLocator.find(in: t.appDirs)
        XCTAssertEqual(found.front?.lastPathComponent, "icon0.png")
        XCTAssertEqual(found.backdrop?.lastPathComponent, "pic1.png")
        let cache = f.root.deletingLastPathComponent().appendingPathComponent("cache")
        let c1 = ArtLocator.cached(found, title: "PPSA00001", cache: cache)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(c1.front), encoding: .utf8), "front-v1")
        try f.write("games/PPSA00001/sce_sys/icon0.png", "front-v2-longer")       // changed source: copied again
        let c2 = ArtLocator.cached(found, title: "PPSA00001", cache: cache)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(c2.front), encoding: .utf8), "front-v2-longer")
        try FileManager.default.removeItem(at: f.root.appendingPathComponent("games/PPSA00001"))   // drive gone: the cache still serves
        let c3 = ArtLocator.cached(ArtLocator.find(in: t.appDirs), title: "PPSA00001", cache: cache)
        XCTAssertNotNil(c3.front)
        XCTAssertEqual(ArtLocator.find(in: []).front, nil)
    }

    func testShaderProbeParse() {
        XCTAssertEqual(ShaderProbe.parse(output: "title PPSA1, Metal renderer: ok\nstate: prepared\n", exitCode: 0), .prepared)
        XCTAssertEqual(ShaderProbe.parse(output: "state: fresh\n", exitCode: 1), .notPrepared)
        XCTAssertEqual(ShaderProbe.parse(output: "state: partial\n", exitCode: 1), .notPrepared)
        XCTAssertEqual(ShaderProbe.parse(output: "Traceback ...", exitCode: 2), .unknown)
    }
}
