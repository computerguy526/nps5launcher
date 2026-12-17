import XCTest
@testable import LauncherCore

final class CompatTests: XCTestCase {
    func bundle(_ f: ScanFixture, _ name: String, version: String) throws -> URL {
        let r = f.home.appendingPathComponent(name); try f.bundle(r, version: version); return r
    }
    func testVersionParse() {
        XCTAssertEqual(BaseVersion.parse("rel20b = Kyty release/v2.0 ..."), BaseVersion(2, 0, build: 2))
        XCTAssertEqual(BaseVersion.parse("v1.5.3"), BaseVersion(1, 5, patch: 3))
        XCTAssertEqual(BaseVersion.parse("v2.0 rel20b")?.description, "v2.0 rel20b")
        XCTAssertNil(BaseVersion.parse("nothing here"))
        XCTAssertTrue(BaseVersion(2, 0, build: 1) < BaseVersion(2, 0, build: 2))
        XCTAssertTrue(BaseVersion(1, 5, patch: 9) < BaseVersion(2, 0))
    }
    func testBundleIDIsPlaysShasum() throws {   // play: cat VERSION.txt | shasum | cut -c1-16 (SHA-1 of "abc" = a9993e364706816a)
        let f = try ScanFixture()
        let b = try bundle(f, "b", version: "abc")
        XCTAssertEqual(Compat.bundleID(of: b), "a9993e364706816a")
        XCTAssertEqual(PlayBundle(root: b).bundleID, "a9993e364706816a")
    }
    func testVerdicts() throws {
        let f = try ScanFixture()
        var c = Compat.current; c.bundleIds = []
        XCTAssertEqual(c.check(bundle: try bundle(f, "a", version: "rel20b x")), .compatible(BaseVersion(2, 0, build: 2)))
        XCTAssertEqual(c.check(bundle: try bundle(f, "o", version: "rel20a x")), .tooOld(BaseVersion(2, 0, build: 1)))
        XCTAssertEqual(c.check(bundle: try bundle(f, "n", version: "rel21a x")), .tooNew(BaseVersion(2, 1, build: 1)))
        XCTAssertEqual(c.check(bundle: try bundle(f, "u", version: "???")), .unknown)
        XCTAssertEqual(c.check(bundle: f.home.appendingPathComponent("none")), .unknown)
        c.bundleIds = ["a9993e364706816a"]
        XCTAssertEqual(c.check(bundle: try bundle(f, "e", version: "abc")), .exact("v2.0 rel20b"))
        XCTAssertTrue(c.message(.tooOld(BaseVersion(1, 5))).contains("older"))
        XCTAssertTrue(c.message(.tooNew(BaseVersion(3, 0))).contains("newer"))
    }
    func testCompatRecordAndVersionFile() throws {
        let c = Compat.current
        XCTAssertEqual(c.launcherVersion, "1.0.0")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("VERSION")).trimmingCharacters(in: .whitespacesAndNewlines), c.launcherVersion)
        let back = try JSONDecoder().decode(Compat.self, from: Data(c.json.utf8))
        XCTAssertEqual(back, c)
        XCTAssertEqual(c.bundleIds, ["10e19400f60ea025"])
    }
}

final class DoctorTests: XCTestCase {
    let good = ["NPS5_DOCTOR_FREE_GB": "100", "NPS5_DOCTOR_ARCH": "arm64", "NPS5_DOCTOR_MACOS": "15.1"]
    func ctx(_ f: ScanFixture, env: [String: String], bundles: [URL] = []) -> DoctorContext {
        DoctorContext(home: f.home, env: env, bundles: bundles + [f.home.appendingPathComponent("nativeps5-v2.0")], volumes: f.volumes)
    }
    func item(_ r: DoctorReport, _ id: String) -> DoctorItem { r.items.first { $0.id == id }! }
    func clt(_ f: ScanFixture) throws -> [String: String] { good }   // CLT probe: real machine unless overridden

    func testBareMacReportsEverythingWithFixes() throws {
        let f = try ScanFixture()
        let env = good.merging(["NPS5_DOCTOR_NO_CLT": "1", "NPS5_DOCTOR_FREE_GB": "3", "NPS5_DOCTOR_ARCH": "x86_64", "NPS5_DOCTOR_MACOS": "13.2"]) { $1 }
        let r = Doctor.check(ctx(f, env: env))
        for id in ["chip", "macos", "disk", "clt", "bundle"] { XCTAssertEqual(item(r, id).status, .problem, id) }
        XCTAssertEqual(item(r, "clt").fixes.first?.command, "xcode-select --install")
        XCTAssertEqual(item(r, "bundle").fixes.first?.kind, .chooseBundle)
        XCTAssertTrue(item(r, "bundle").detail.contains("START-HERE"))
        XCTAssertEqual(item(r, "games").status, .skipped)
        XCTAssertFalse(r.ready)
        XCTAssertEqual(r.mode, "v2.0")
        XCTAssertNil(r.items.first { $0.kitOnly })   // no Homebrew for v2.0
    }
    func testBundleThenGames() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("nativeps5-v2.0")
        try f.bundle(b, version: "rel20b")
        var r = Doctor.check(ctx(f, env: good.merging(["NPS5_DOCTOR_NO_CLT": "1"]) { $1 }))
        XCTAssertEqual(item(r, "bundle").status, .ok)
        XCTAssertEqual(item(r, "compat").status, .ok)
        XCTAssertEqual(item(r, "games").status, .problem)
        XCTAssertEqual(item(r, "games").fixes.first?.target, b.appendingPathComponent("games").path)
        XCTAssertEqual(item(r, "brew").status, .skipped)
        try f.file(b.appendingPathComponent("games/x PPSA11111 y.pkg"))
        r = Doctor.check(ctx(f, env: good.merging(["NPS5_DOCTOR_NO_CLT": "1"]) { $1 }))
        XCTAssertEqual(item(r, "games").status, .ok)
        XCTAssertEqual(r.problems, 1)   // only the tools remain
        XCTAssertEqual(item(r, "clt").status, .problem)
    }
    func testWrongVersionBundles() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("nativeps5-v2.0")
        try f.bundle(b, version: "rel21a")
        XCTAssertEqual(item(Doctor.check(ctx(f, env: good)), "compat").status, .warn)
        try f.bundle(b, version: "rel20a")
        XCTAssertEqual(item(Doctor.check(ctx(f, env: good)), "compat").status, .problem)
    }
    func testKitNeedsHomebrewAndMetal() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("nativeps5-v2.0")
        try f.bundle(b, version: "v1.5.3")
        let prefix = f.base.appendingPathComponent("brew")
        try f.fm.createDirectory(at: prefix, withIntermediateDirectories: true)
        let env = good.merging(["NPS5_BREW_PREFIX": prefix.path, "NPS5_DOCTOR_NO_METAL": "1"]) { $1 }
        var r = Doctor.check(ctx(f, env: env))
        XCTAssertEqual(r.mode, "v1.5 compare kit")
        XCTAssertEqual(item(r, "brew").status, .problem)
        for fm in Doctor.kitFormulas { XCTAssertEqual(item(r, "brew-\(fm)").status, .problem) }
        XCTAssertEqual(item(r, "metal").status, .problem)
        // Homebrew present, formulas one by one
        try f.file(prefix.appendingPathComponent("bin/brew")); try f.fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: prefix.appendingPathComponent("bin/brew").path)
        try f.fm.createDirectory(at: prefix.appendingPathComponent("opt/sdl3"), withIntermediateDirectories: true)
        r = Doctor.check(ctx(f, env: env))
        XCTAssertEqual(item(r, "brew").status, .ok)
        XCTAssertEqual(item(r, "brew-sdl3").status, .ok)
        XCTAssertEqual(item(r, "brew-spirv-tools").fixes.first?.command, "\(prefix.path)/bin/brew install spirv-tools")
    }
    func testToolsLayouts() throws {
        let f = try ScanFixture()
        func tool(_ rel: String) throws { let u = f.base.appendingPathComponent(rel); try f.file(u); try f.fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path) }
        let clt = f.base.appendingPathComponent("CLT").path, xc = f.base.appendingPathComponent("Xcode").path
        try tool("CLT/usr/bin/clang"); try tool("CLT/usr/bin/python3")
        XCTAssertTrue(Doctor.toolsComplete(developerDir: clt))
        try tool("Xcode/usr/bin/python3")                                   // Xcode: python3 in usr/bin, clang inside the toolchain
        XCTAssertFalse(Doctor.toolsComplete(developerDir: xc))
        try tool("Xcode/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang")
        XCTAssertTrue(Doctor.toolsComplete(developerDir: xc))
        XCTAssertFalse(Doctor.toolsComplete(developerDir: f.base.appendingPathComponent("none").path))
    }
    func testJSONAndText() throws {
        let f = try ScanFixture()
        let r = Doctor.check(ctx(f, env: good))
        XCTAssertNoThrow(try JSONDecoder().decode(DoctorReport.self, from: Data(r.json.utf8)))
        XCTAssertTrue(r.text.contains("[FIX ]"))
    }
}

final class HomebrewAndMigrationTests: XCTestCase {
    func testHomebrewRules() {
        for id in ["PPSA47402", "PPSA99050", "PPSA99997", "PPSA99300", "PPSA99123"] { XCTAssertTrue(HomebrewFilter.isHomebrew(id: id), id) }
        XCTAssertFalse(HomebrewFilter.isHomebrew(id: "PPSA21567"))
        XCTAssertTrue(HomebrewFilter.isHomebrew(id: "PPSA12345", path: "/x/testbed/a"))
        XCTAssertFalse(HomebrewFilter.isHomebrew(id: nil, path: "/x/testbedding/a"))
        var s = LauncherSettings(); XCTAssertFalse(s.showHomebrew); s.showHomebrew = true
        let d = try! JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(s)); XCTAssertTrue(d.showHomebrew)
    }
    func testScanFilterAndMerge() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("nativeps5-v2.0"); try f.bundle(b, version: "rel20b")
        let other = f.home.appendingPathComponent("old"); try f.bundle(other, version: "rel20b", profile: ("PPSA21567", "Astro"))
        try f.app(other.appendingPathComponent("scratch/apps/Astro.app"), id: "PPSA21567", frameworks: ["keel_gpu.dylib"])
        try f.file(other.appendingPathComponent("scratch/apps/.PPSA21567.built"))
        try f.app(f.home.appendingPathComponent("testbed/Syobon.app"), id: "PPSA47402", frameworks: [])
        try f.dump(f.home.appendingPathComponent("lab/PPSA99050"), id: "PPSA99050")
        let r = f.scanner().scan(roots: [ScanRoot(path: f.home.path, origin: .user)])
        XCTAssertTrue(r.items.contains { $0.titleID == "PPSA47402" })
        let clean = HomebrewFilter.filter(r)
        XCTAssertFalse(clean.items.contains { $0.titleID == "PPSA47402" || $0.titleID == "PPSA99050" })
        XCTAssertTrue(clean.items.contains { $0.titleID == "PPSA21567" })
        // migration: the working build elsewhere becomes a playable entry that runs with its own bundle
        let titles = FoundMerge.merge(PlayBundle(root: b).titles(), scan: clean, bundle: b)
        let astro = try XCTUnwrap(titles.first { $0.id == "PPSA21567" })
        XCTAssertEqual(astro.runBundle, other.standardizedFileURL.path)
        XCTAssertEqual(astro.state, .ready); XCTAssertTrue(astro.playable); XCTAssertEqual(astro.name, "Astro")
        XCTAssertFalse(titles.contains { $0.id == "PPSA47402" })
    }
    func testNonFunctionalBuildsStayInBuilds() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("nativeps5-v2.0"); try f.bundle(b, version: "rel20b")
        let other = f.home.appendingPathComponent("old"); try f.bundle(other, version: "rel20b", profile: ("PPSA21567", "Astro"))
        try f.app(other.appendingPathComponent("scratch/apps/Astro.app"), id: "PPSA21567", frameworks: ["keel_gpu.dylib"])   // no .built marker
        let r = f.scanner().scan(roots: [ScanRoot(path: f.home.path, origin: .user)])
        let t = FoundMerge.merge(PlayBundle(root: b).titles(), scan: r, bundle: b).first { $0.id == "PPSA21567" }!
        XCTAssertNil(t.runBundle); XCTAssertFalse(t.playable); XCTAssertEqual(t.found, 1)
    }
    func testArtForFoundSourcesAndCacheFirst() throws {
        let f = try ScanFixture()
        let cache = f.base.appendingPathComponent("cache")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!
        let dump = f.home.appendingPathComponent("dumps/PPSA11111")
        try f.fm.createDirectory(at: dump.appendingPathComponent("sce_sys"), withIntermediateDirectories: true)
        try png.write(to: dump.appendingPathComponent("sce_sys/icon0.png")); try png.write(to: dump.appendingPathComponent("sce_sys/pic1.png"))
        var src = FoundItem(path: dump.path, kind: .source); src.titleID = "PPSA11111"; src.sourceForm = "dump"
        // a built app carrying sce_sys
        let app = f.home.appendingPathComponent("A.app"); try f.fm.createDirectory(at: app.appendingPathComponent("Contents/Resources/sce_sys"), withIntermediateDirectories: true)
        try png.write(to: app.appendingPathComponent("Contents/Resources/sce_sys/icon0.png"))
        var ap = FoundItem(path: app.path, kind: .app); ap.titleID = "PPSA22222"
        XCTAssertNil(ArtLocator.cachedOnly("PPSA11111", cache: cache).front)
        let a = ArtLocator.fill(ArtSet(), items: [src], title: "PPSA11111", cache: cache)
        XCTAssertNotNil(a.front); XCTAssertNotNil(a.backdrop)
        XCTAssertNotNil(ArtLocator.fill(ArtSet(), items: [ap], title: "PPSA22222", cache: cache).front)
        // the source is gone (drive unplugged): the cache still answers, with no source touched
        try f.fm.removeItem(at: dump)
        let c = ArtLocator.cachedOnly("PPSA11111", cache: cache)
        XCTAssertNotNil(c.front); XCTAssertNotNil(c.backdrop)
        // an offline item is never read
        var off = src; off.offline = true
        XCTAssertNil(ArtLocator.fill(ArtSet(), items: [off], title: "PPSA33333", cache: cache).front)
    }
}
