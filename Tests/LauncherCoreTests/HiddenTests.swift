import XCTest
@testable import LauncherCore

final class HiddenTests: XCTestCase {
    func testRulesByIDAndPathBoundary() {
        let r = HiddenRules(titles: ["PPSA00001", " "], paths: ["/x/priv", "~/secret/"])
        XCTAssertTrue(r.hides(id: "PPSA00001"))
        XCTAssertFalse(r.hides(id: "PPSA00002"))
        XCTAssertTrue(r.hidesPath("/x/priv"))
        XCTAssertTrue(r.hidesPath("/x/priv/a/b"))
        XCTAssertFalse(r.hidesPath("/x/private"))
        XCTAssertTrue(r.hidesPath(NSHomeDirectory() + "/secret/g"))
        XCTAssertFalse(HiddenRules().hides(id: "PPSA00001", path: "/x"))
    }
    func testSettingsRoundTripAndDefaults() throws {
        var s = LauncherSettings()
        XCTAssertTrue(s.hiddenTitles.isEmpty); XCTAssertFalse(s.showHidden)
        s.hide(title: "PPSA00001"); s.hide(title: "PPSA00001"); s.hide(path: "/x/priv")
        XCTAssertEqual(s.hiddenTitles, ["PPSA00001"])
        let d = try JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(d.hiddenTitles, ["PPSA00001"]); XCTAssertEqual(d.hiddenPaths, ["/x/priv"])
        var u = d; u.unhide(title: "PPSA00001"); u.unhide(path: "/x/priv")
        XCTAssertTrue(u.hiddenTitles.isEmpty && u.hiddenPaths.isEmpty)
        // an old file without the fields still loads
        let old = try JSONDecoder().decode(LauncherSettings.self, from: Data("{\"schema\":1}".utf8))
        XCTAssertTrue(old.hiddenTitles.isEmpty && old.hiddenPaths.isEmpty && !old.showHidden)
    }
    func testScanAndLibraryFilter() throws {
        let f = try ScanFixture()
        let b = f.home.appendingPathComponent("nativeps5-v2.0"); try f.bundle(b, version: "rel20b")
        try f.dump(f.home.appendingPathComponent("a/PPSA00001"), id: "PPSA00001")
        try f.dump(f.home.appendingPathComponent("b/PPSA00002"), id: "PPSA00002")
        try f.dump(f.home.appendingPathComponent("vault/PPSA00003"), id: "PPSA00003")
        let r = f.scanner().scan(roots: [ScanRoot(path: f.home.path, origin: .user)])
        for id in ["PPSA00001", "PPSA00002", "PPSA00003"] { XCTAssertTrue(r.items.contains { $0.titleID == id }, id) }
        let rules = HiddenRules(titles: ["PPSA00001"], paths: [f.home.appendingPathComponent("vault").path])
        let c = rules.filter(r)
        XCTAssertEqual(Set(c.items.compactMap(\.titleID)).intersection(["PPSA00001", "PPSA00002", "PPSA00003"]), ["PPSA00002"])
        // "Found elsewhere": a game known only from the scan does not come back
        let hiddenSet = rules.filter(FoundMerge.merge(PlayBundle(root: b).titles(), scan: c, bundle: b))
        XCTAssertFalse(hiddenSet.contains { $0.id == "PPSA00001" || $0.id == "PPSA00003" })
        XCTAssertTrue(hiddenSet.contains { $0.id == "PPSA00002" })
        // not hidden: everything stays
        XCTAssertEqual(HiddenRules().filter(r), r)
        // a title with a profile in the bundle is filtered by id
        var t = Title(id: "PPSA00001", name: "Example"); t.gameLocation = nil
        XCTAssertEqual(rules.filter([t, Title(id: "PPSA00009", name: "Other")]).map(\.id), ["PPSA00009"])
    }
}
