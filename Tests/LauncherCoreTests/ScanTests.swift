import XCTest
@testable import LauncherCore

/// A fake machine: a home folder, a /Volumes folder with an external drive, synthetic bundles / apps / packs / packages.
final class ScanFixture {
    let base: URL, home: URL, volumes: URL, t5: URL
    let fm = FileManager.default
    init() throws {
        base = fm.temporaryDirectory.appendingPathComponent("nps5-scan-tests-\(UUID().uuidString)")
        home = base.appendingPathComponent("home"); volumes = base.appendingPathComponent("Volumes"); t5 = volumes.appendingPathComponent("T5")
        for d in [home, volumes, t5] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
    }
    deinit { try? fm.removeItem(at: base) }

    func file(_ u: URL, _ text: String = "x") throws { try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try text.write(to: u, atomically: true, encoding: .utf8) }
    func bundle(_ root: URL, version: String, readme: String? = nil, profile: (String, String)? = ("PPSA11111", "Fake Game")) throws {
        try file(root.appendingPathComponent("play"), "#!/bin/bash\n")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("play").path)
        try file(root.appendingPathComponent("VERSION.txt"), version)
        if let r = readme { try file(root.appendingPathComponent("README-M5.md"), r) }
        try fm.createDirectory(at: root.appendingPathComponent("nativeps5/games"), withIntermediateDirectories: true)
        if let (id, n) = profile { try file(root.appendingPathComponent("nativeps5/games/\(id)/game.tsv"), "key\tvalue\nname\t\(n)\n") }
    }
    @discardableResult
    func app(_ dir: URL, id: String, frameworks: [String], name: String = "Fake Game", executable: Bool = true) throws -> URL {
        let c = dir.appendingPathComponent("Contents")
        try fm.createDirectory(at: c.appendingPathComponent("Frameworks"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.nativeps5.\(id)", "CFBundleName": name, "CFBundleShortVersionString": "01.002.000"], format: .xml, options: 0)
        try plist.write(to: c.appendingPathComponent("Info.plist"))
        try file(c.appendingPathComponent("MacOS/nps5-title"), "#!/bin/sh\n")
        if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: c.appendingPathComponent("MacOS/nps5-title").path) }
        for f in frameworks { try file(c.appendingPathComponent("Frameworks/\(f)"), "lib") }
        return dir
    }
    func pkg(_ u: URL, contentID: String, magic: [UInt8] = [0x7F, 0x46, 0x49, 0x48]) throws {
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (Data(magic) + Data(repeating: 0, count: 0x3c) + Data(contentID.utf8) + Data(repeating: 0xAB, count: 8192)).write(to: u)
    }
    func dump(_ u: URL, id: String) throws { try file(u.appendingPathComponent("sce_sys/param.json"), "{\"titleId\": \"\(id)\"}") }
    func pack(_ u: URL, id: String, bundleID: String) throws {
        let tmp = base.appendingPathComponent("packtmp-\(UUID().uuidString)"); try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try file(tmp.appendingPathComponent("pack.json"), "{\"format\":\"nps5pack/1\",\"title\":\"\(id)\",\"app\":\"Fake Game.app\",\"bundle\":\"\(bundleID)\",\"made\":\"2026-12-01 10:00:00\"}")
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.currentDirectoryURL = tmp
        p.arguments = ["-q", u.path, "pack.json"]; try p.run(); p.waitUntilExit()
        try? fm.removeItem(at: tmp)
    }
    func scanner(spotlight: @escaping (String) -> [String] = { _ in [] }, depth: Int = 4) -> BuildScanner {
        var o = ScanOptions(); o.maxDepth = depth; o.useSpotlight = true
        return BuildScanner(options: o, spotlight: spotlight)
    }
}

final class ScanTests: XCTestCase {
    func testClassifiesEveryKindOnAFakeExternalVolume() throws {
        let f = try ScanFixture()
        let b = f.t5.appendingPathComponent("transport/bundle-v2")
        try f.bundle(b, version: "rel20b = something\n", readme: "# nativeps5 v2.0 release candidate\n")
        try f.app(b.appendingPathComponent("scratch/apps/Fake Game.app"), id: "PPSA11111", frameworks: ["libnps5_gpu.dylib", "libvulkan.1.dylib"])
        try f.file(b.appendingPathComponent("scratch/apps/.PPSA11111.built"), "2026-12-01\n")
        try f.pkg(f.t5.appendingPathComponent("ps5/PPSA22222/EP9000-PPSA22222_00-X.pkg"), contentID: "")
        try f.pkg(f.t5.appendingPathComponent("ps5/other/renamed.pkg"), contentID: "EP9000-PPSA33333_00-0000")   // id only in the header
        try f.dump(f.t5.appendingPathComponent("dumps/game-a"), id: "PPSA44444")
        try f.pack(f.t5.appendingPathComponent("packs/nps5-pack-PPSA11111-20261201-100000.zip"), id: "PPSA11111", bundleID: "abcdabcdabcdabcd")
        try f.file(f.t5.appendingPathComponent("old/v1.5.2/play.sh"), "#!/bin/bash\n"); try f.file(f.t5.appendingPathComponent("old/v1.5.2/VERSION.txt"), "v1.5.2\n")
        let r = f.scanner().scan(roots: [ScanRoot(path: f.t5.path)])
        XCTAssertEqual(r.items(.bundle).count, 1)
        XCTAssertEqual(r.items(.bundle)[0].version, "v2.0 (rel20b)")
        XCTAssertEqual(r.items(.bundle)[0].stack, .v2)
        XCTAssertEqual(r.items(.bundle)[0].profiles?["PPSA11111"], "Fake Game")
        XCTAssertEqual(r.items(.app).count, 1)
        XCTAssertEqual(r.items(.app)[0].titleID, "PPSA11111")
        XCTAssertEqual(r.items(.app)[0].ownerBundle, b.standardizedFileURL.path)
        XCTAssertEqual(r.items(.app)[0].version, "01.002.000")
        XCTAssertEqual(r.items(.app)[0].volume, nil)   // the fixture volume is not under /Volumes
        XCTAssertEqual(Set(r.items(.source).compactMap(\.titleID)), ["PPSA22222", "PPSA33333", "PPSA44444"])
        XCTAssertEqual(r.items(.source).first { $0.titleID == "PPSA44444" }?.sourceForm, "dump")
        XCTAssertEqual(r.items(.pack).count, 1)
        XCTAssertEqual(r.items(.pack)[0].packBundleID, "abcdabcdabcdabcd")
        XCTAssertEqual(r.items(.pack)[0].titleID, "PPSA11111")
        XCTAssertEqual(r.items(.oldRelease).count, 1)
        XCTAssertEqual(r.items(.oldRelease)[0].version, "v1.5.2")
        XCTAssertEqual(r.items(.oldRelease)[0].stack, .older)
    }

    func testStackClassification() {
        XCTAssertEqual(BuildScanner.appStack(frameworks: ["libnps5_gpu.dylib", "libvulkan.1.dylib"], hasSeal: true), .v2)
        XCTAssertEqual(BuildScanner.appStack(frameworks: ["kyty_gpu_psm.dylib"], hasSeal: false), .v2)
        XCTAssertEqual(BuildScanner.appStack(frameworks: ["libvulkan.1.dylib", "libvulkan_kosmickrisp.dylib", "libSDL2.dylib"], hasSeal: false), .older)
        XCTAssertEqual(BuildScanner.appStack(frameworks: ["libSDL2.dylib"], hasSeal: false), .unknown)
    }

    func testOlderAppAndNotAnApp() throws {
        let f = try ScanFixture()
        try f.app(f.home.appendingPathComponent("Applications/Old.app"), id: "PPSA55555", frameworks: ["libvulkan.1.dylib", "libvulkan_kosmickrisp.dylib"])
        try f.app(f.home.appendingPathComponent("Applications/NoExe.app"), id: "PPSA66666", frameworks: [], executable: false)
        let other = f.home.appendingPathComponent("Applications/Other.app/Contents"); try f.fm.createDirectory(at: other, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.x"], format: .xml, options: 0).write(to: other.appendingPathComponent("Info.plist"))
        let r = f.scanner().scan(roots: [ScanRoot(path: f.home.appendingPathComponent("Applications").path)])
        XCTAssertEqual(r.items(.app).map(\.titleID), ["PPSA55555"])
        XCTAssertEqual(r.items(.app)[0].stack, .older)
        XCTAssertNil(r.items(.app)[0].ownerBundle)
        XCTAssertEqual(FoundMerge.needsBundleText(r.items(.app)[0]), "needs its bundle (older release)")
        XCTAssertNil(FoundMerge.playBundle(for: r.items(.app)[0], scan: r))
    }

    func testDepthLimitAndSkipRules() throws {
        let f = try ScanFixture()
        let r0 = f.home.appendingPathComponent("root")
        try f.pkg(r0.appendingPathComponent("a/b/c/d/PPSA10001.pkg"), contentID: "")          // listing depth 4: found
        try f.pkg(r0.appendingPathComponent("a/b/c/d/e/PPSA10002.pkg"), contentID: "")        // depth 5: not found
        try f.pkg(r0.appendingPathComponent(".git/PPSA10003.pkg"), contentID: "")
        try f.pkg(r0.appendingPathComponent("node_modules/PPSA10004.pkg"), contentID: "")
        try f.pkg(r0.appendingPathComponent("Library/Caches/PPSA10005.pkg"), contentID: "")
        try f.pkg(r0.appendingPathComponent("x.sparsebundle/PPSA10006.pkg"), contentID: "")
        try f.pkg(r0.appendingPathComponent("DLC/PPSA10007.pkg"), contentID: "")              // add-ons are not games
        try f.pkg(r0.appendingPathComponent("PPSA10008-DLC-pack.pkg"), contentID: "")
        try f.pkg(r0.appendingPathComponent("installer.pkg"), contentID: "", magic: [0x78, 0x61, 0x72, 0x21])   // a macOS installer: no PS header
        let r = f.scanner().scan(roots: [ScanRoot(path: r0.path)])
        XCTAssertEqual(r.items(.source).compactMap(\.titleID), ["PPSA10001"])
        let shallow = f.scanner(depth: 2).scan(roots: [ScanRoot(path: r0.path)])
        XCTAssertTrue(shallow.items(.source).isEmpty)
        // a symlinked folder is not followed
        try f.fm.createSymbolicLink(at: r0.appendingPathComponent("link"), withDestinationURL: r0.appendingPathComponent("a"))
        XCTAssertEqual(f.scanner().scan(roots: [ScanRoot(path: r0.path)]).items(.source).count, 1)
    }

    func testTimeBudgetStopsAWalk() throws {
        let f = try ScanFixture()
        for i in 0..<30 { try f.file(f.home.appendingPathComponent("big/d\(i)/f.txt")) }
        var o = ScanOptions(); o.rootBudget = -1; o.useSpotlight = false
        let r = BuildScanner(options: o).scan(roots: [ScanRoot(path: f.home.appendingPathComponent("big").path)])
        XCTAssertTrue(r.roots[0].truncated)
    }

    func testDisabledAndMissingRoots() throws {
        let f = try ScanFixture()
        try f.pkg(f.home.appendingPathComponent("r/PPSA10001.pkg"), contentID: "")
        let r = f.scanner().scan(roots: [ScanRoot(path: f.home.appendingPathComponent("r").path, enabled: false), ScanRoot(path: "/nonexistent-nps5-root")])
        XCTAssertTrue(r.items.isEmpty)
        XCTAssertTrue(r.roots.contains { $0.missing })
    }

    func testSpotlightCandidatesAreCheckedAndAdded() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("elsewhere/bundle")
        try f.bundle(b, version: "v1.5.2\n")
        try f.app(b.appendingPathComponent("scratch/apps/G.app"), id: "PPSA11111", frameworks: ["libvulkan.1.dylib"])
        let pk = f.home.appendingPathComponent("odd/PPSA77777.pkg"); try f.pkg(pk, contentID: "")
        let junk = f.home.appendingPathComponent("odd/Library/PPSA88888.pkg"); try f.pkg(junk, contentID: "")
        let sp = f.scanner(spotlight: { q in
            if q.contains("CFBundleIdentifier") { return [b.appendingPathComponent("scratch/apps/G.app").path, "/gone/App.app"] }
            if q.contains(".pkg") { return [pk.path, junk.path] }
            return []
        })
        let r = sp.scan(roots: [])   // no roots: only Spotlight
        XCTAssertEqual(r.spotlightHits, 4)
        XCTAssertEqual(r.items(.app).count, 1)
        XCTAssertEqual(r.items(.bundle).count, 1)          // the app's bundle comes with it
        XCTAssertEqual(r.items(.bundle)[0].stack, .older)  // v1.5.2
        XCTAssertEqual(r.items(.source).compactMap(\.titleID), ["PPSA77777"])   // the Library path is skipped
        XCTAssertNotNil(FoundMerge.playBundle(for: r.items(.app)[0], scan: r))
    }

    func testIncrementalRescanReusesUnchangedItems() throws {
        let f = try ScanFixture()
        let r0 = f.home.appendingPathComponent("r")
        let p = r0.appendingPathComponent("PPSA10001.pkg"); try f.pkg(p, contentID: "")
        try f.pack(r0.appendingPathComponent("nps5-pack-PPSA10002-20261201-100000.zip"), id: "PPSA10002", bundleID: "0123456789abcdef")
        try f.app(r0.appendingPathComponent("A.app"), id: "PPSA10003", frameworks: ["libnps5_gpu.dylib"])
        try f.dump(r0.appendingPathComponent("dump"), id: "PPSA10004")
        let s = f.scanner(), root = ScanRoot(path: r0.path)
        let first = s.scan(roots: [root])
        XCTAssertEqual(first.items.count, 4); XCTAssertEqual(first.classified, 4); XCTAssertEqual(first.reused, 0)
        let second = s.scan(roots: [root], cache: first.items)
        XCTAssertEqual(second.items.count, 4); XCTAssertEqual(second.reused, 4); XCTAssertEqual(second.classified, 0)
        // a changed file is read again, the others are not
        try f.fm.setAttributes([.modificationDate: Date().addingTimeInterval(100)], ofItemAtPath: p.path)
        let third = s.scan(roots: [root], cache: second.items)
        XCTAssertEqual(third.classified, 1); XCTAssertEqual(third.reused, 3)
        // a deleted file disappears
        try f.fm.removeItem(at: p)
        XCTAssertEqual(s.scan(roots: [root], cache: third.items).items.count, 3)
    }

    func testItemsOnAnUnmountedDriveStayListedAsOffline() throws {
        var cached = FoundItem(path: "/Volumes/NPS5-TEST-NOT-MOUNTED/ps5/PPSA10001.pkg", kind: .source)
        cached.titleID = "PPSA10001"
        let gone = FoundItem(path: "/tmp/nps5-test-deleted-\(UUID().uuidString)/x.pkg", kind: .source)
        let r = BuildScanner(options: { var o = ScanOptions(); o.useSpotlight = false; return o }()).scan(roots: [], cache: [cached, gone])
        XCTAssertEqual(r.items.count, 1)
        XCTAssertEqual(r.items[0].offline, true)
        XCTAssertEqual(r.items[0].volume, "NPS5-TEST-NOT-MOUNTED")
        XCTAssertEqual(r.items[0].place, "NPS5-TEST-NOT-MOUNTED ▸ ps5/PPSA10001.pkg")
    }

    func testScanStoreRoundTrip() throws {
        let f = try ScanFixture()
        try f.pkg(f.home.appendingPathComponent("r/PPSA10001.pkg"), contentID: "")
        let r = f.scanner().scan(roots: [ScanRoot(path: f.home.appendingPathComponent("r").path)])
        let u = f.base.appendingPathComponent("cache/scan.json")
        ScanStore.save(r, to: u)
        let back = try XCTUnwrap(ScanStore.load(u))
        XCTAssertEqual(back.items, r.items)
    }

    func testAutomaticRootsFromAFakeMachine() throws {
        let f = try ScanFixture()
        for d in ["nativeps5-v2.0", "nps5val", "Applications", "Downloads", "Documents", "other"] { try f.fm.createDirectory(at: f.home.appendingPathComponent(d), withIntermediateDirectories: true) }
        try f.fm.createDirectory(at: f.volumes.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try f.fm.createSymbolicLink(at: f.volumes.appendingPathComponent("Macintosh HD"), withDestinationURL: URL(fileURLWithPath: "/"))
        let off = f.home.appendingPathComponent("Downloads").standardizedFileURL.path
        let roots = ScanRoots.automatic(home: f.home, volumes: f.volumes, extra: ["/some/bundle"], user: [ScanRoot(path: "/user/dir", origin: .user, enabled: false)], off: [off])
        let paths = roots.map { ($0.path as NSString).lastPathComponent }
        XCTAssertTrue(paths.contains("T5")); XCTAssertTrue(paths.contains("nativeps5-v2.0")); XCTAssertTrue(paths.contains("nps5val"))
        XCTAssertTrue(paths.contains("Applications")); XCTAssertTrue(paths.contains("Downloads"))
        XCTAssertFalse(paths.contains("Macintosh HD")); XCTAssertFalse(paths.contains(".hidden")); XCTAssertFalse(paths.contains("other")); XCTAssertFalse(paths.contains("Documents"))
        XCTAssertEqual(roots.first { $0.path.hasSuffix("Downloads") }?.enabled, false)
        XCTAssertEqual(roots.first { $0.path == "/some/bundle" }?.origin, .bundle)
        XCTAssertEqual(roots.first { $0.path == "/user/dir" }?.enabled, false)
    }

    func testBundleVersionAndID() {
        XCTAssertEqual(BuildScanner.bundleVersion(texts: ["# nativeps5 v2.0 release candidate", "rel20b-pk1 = x"], folderName: "x").label, "v2.0 (rel20b-pk1)")
        XCTAssertEqual(BuildScanner.bundleVersion(texts: [""], folderName: "nativeps5-v1.5.2").label, "v1.5.2")
        XCTAssertEqual(BuildScanner.bundleVersion(texts: [""], folderName: "nativeps5-v1.5.2").major, 1)
        XCTAssertNil(BuildScanner.bundleVersion(texts: [""], folderName: "stuff").label)
        // play's bundle_id() = first 16 hex of sha1 of VERSION.txt; sha1("abc") = a9993e364706816aba3e25717850c26c9cd0d89d
        XCTAssertEqual(BuildScanner.bundleID(versionTxt: Data("abc".utf8)), "a9993e364706816a")
    }

    func testMergeAddsGamesFoundOnlyElsewhereAndPackFit() throws {
        let f = try ScanFixture()
        let cur = f.home.appendingPathComponent("cur"), old = f.t5.appendingPathComponent("oldbundle")
        try f.bundle(cur, version: "abc", profile: ("PPSA11111", "Cur Game"))
        try f.bundle(old, version: "v1.5.2 other", profile: ("PPSA99999", "Only In Old"))
        try f.pkg(f.t5.appendingPathComponent("ps5/PPSA11111/PPSA11111-G.pkg"), contentID: "")
        try f.pkg(f.t5.appendingPathComponent("ps5/PPSA99999/PPSA99999-H.pkg"), contentID: "")
        try f.pack(f.t5.appendingPathComponent("p/nps5-pack-PPSA11111-20261201-100000.zip"), id: "PPSA11111", bundleID: BuildScanner.bundleID(versionTxt: Data("abc".utf8)))
        try f.pack(f.t5.appendingPathComponent("p/nps5-pack-PPSA11111-20261202-100000.zip"), id: "PPSA11111", bundleID: BuildScanner.bundleID(versionTxt: Data("v1.5.2 other".utf8)))
        try f.pack(f.t5.appendingPathComponent("p/nps5-pack-PPSA11111-20261203-100000.zip"), id: "PPSA11111", bundleID: "ffffffffffffffff")
        let scan = f.scanner().scan(roots: [ScanRoot(path: f.t5.path)])
        let bundle = PlayBundle(root: cur)
        let titles = FoundMerge.merge(bundle.titles(), scan: scan, bundle: cur)
        let a = try XCTUnwrap(titles.first { $0.id == "PPSA11111" })
        XCTAssertEqual(a.state, .foundElsewhere)       // not in this bundle's games/, but found on the drive
        XCTAssertEqual(a.found, 4)                      // one pkg + three packs
        XCTAssertEqual(a.chipLabel, "Found on this Mac")   // the fixture drive is outside /Volumes
        let b = try XCTUnwrap(titles.first { $0.id == "PPSA99999" })
        XCTAssertEqual(b.name, "Only In Old"); XCTAssertFalse(b.hasProfile); XCTAssertFalse(b.playable)
        XCTAssertEqual(b.state, .foundElsewhere)
        let fits = scan.items(.pack).sorted { $0.path < $1.path }.map { FoundMerge.packFit($0, currentBundleID: bundle.bundleID, scan: scan) }
        XCTAssertEqual(fits[0], .fits)
        if case .otherBundle(let v) = fits[1] { XCTAssertEqual(v, "v1.5.2") } else { XCTFail("expected otherBundle, got \(fits[1])") }
        XCTAssertEqual(fits[2], .unknown)
        // a title that is installed in the bundle keeps its state; the found item is still counted
        try f.pkg(cur.appendingPathComponent("games/PPSA11111.pkg"), contentID: "")
        let t2 = FoundMerge.merge(bundle.titles(), scan: scan, bundle: cur)
        XCTAssertEqual(t2.first { $0.id == "PPSA11111" }?.state, .needsFirstStart)
        XCTAssertGreaterThan(t2.first { $0.id == "PPSA11111" }?.found ?? 0, 0)
        // the bundle's own games/ is "current", not "elsewhere"
        let inside = FoundItem(path: cur.appendingPathComponent("games/PPSA11111.pkg").path, kind: .source)
        XCTAssertFalse(FoundMerge.isElsewhere(inside, bundle: cur))
    }

    func testCopyPlanChecksSpaceAndNeverOverwrites() throws {
        let f = try ScanFixture()
        let cur = f.home.appendingPathComponent("cur"); try f.bundle(cur, version: "v2.0")
        let src = f.t5.appendingPathComponent("PPSA11111.pkg"); try f.pkg(src, contentID: "")
        var c = CopyPlan.check(source: src, bundle: PlayBundle(root: cur))
        XCTAssertGreaterThan(c.size, 8000); XCTAssertTrue(c.enough); XCTAssertFalse(c.exists)
        try CopyPlan.perform(c, source: src)
        XCTAssertTrue(f.fm.fileExists(atPath: cur.appendingPathComponent("games/PPSA11111.pkg").path))
        XCTAssertTrue(f.fm.fileExists(atPath: src.path))     // the source stays
        c = CopyPlan.check(source: src, bundle: PlayBundle(root: cur))
        XCTAssertTrue(c.exists)
        XCTAssertThrowsError(try CopyPlan.perform(c, source: src))
        var big = c; big.exists = false; big.size = Int64.max / 2
        XCTAssertFalse(big.enough); XCTAssertThrowsError(try CopyPlan.perform(big, source: src))
    }

    func testSettingsKeepSearchLocationsAndReportRenders() throws {
        var s = LauncherSettings()
        s.searchLocations = [SearchLocation(path: "/x/y"), SearchLocation(path: "/z", enabled: false)]; s.searchOff = ["/Users/Shared"]
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-set-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: u) }
        try s.save(to: u)
        let back = LauncherSettings.load(from: u)
        XCTAssertEqual(back.searchLocations.map(\.isOn), [true, false]); XCTAssertEqual(back.searchOff, ["/Users/Shared"])
        var r = ScanResult(); var i = FoundItem(path: "/Volumes/T5/a.pkg", kind: .source); i.titleID = "PPSA11111"; r.items = [i]
        let t = ScanReport.text(r)
        XCTAssertTrue(t.contains("Game source 1")); XCTAssertTrue(t.contains("PPSA11111")); XCTAssertTrue(t.contains("T5 ▸ a.pkg"))
    }
}
