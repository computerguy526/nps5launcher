import XCTest
@testable import LauncherCore

final class LaunchTests: XCTestCase {
    let builtin = DisplayInfo(id: 1, uuid: "UU-BUILTIN", name: "Built-in", isBuiltin: true, isMain: true, width: 1728, height: 1117, index: 0)
    let ext = DisplayInfo(id: 2, uuid: "UU-EXT", name: "DELL", isBuiltin: false, isMain: false, width: 3840, height: 2160, index: 1)
    let ext2 = DisplayInfo(id: 3, uuid: "UU-EXT2", name: "LG", isBuiltin: false, isMain: false, width: 2560, height: 1440, index: 2)
    var two: [DisplayInfo] { [builtin, ext] }
    let b = PlayBundle(root: URL(fileURLWithPath: "/Users/x/nativeps5-v2.0"))

    func testDefaultIsCentredEightyPercentOnMain() {
        let words = LaunchPolicy.envWords(.default, displays: two)
        XCTAssertEqual(words, ["NPS5_WINDOW_SCREEN=main:center", "NPS5_WINDOW_PERCENT=80"])
        XCTAssertEqual(LaunchChoice.default.percent, 80)
    }
    func testWindowAndFullscreenWords() {
        XCTAssertEqual(LaunchPolicy.envWords(LaunchChoice(mode: .window, displayUUID: "UU-BUILTIN", percent: 60), displays: two),
                       ["NPS5_WINDOW_SCREEN=builtin:center", "NPS5_WINDOW_PERCENT=60"])
        XCTAssertEqual(LaunchPolicy.envWords(LaunchChoice(mode: .fullscreen, displayUUID: "UU-EXT"), displays: two),
                       ["NPS5_WINDOW_SCREEN=1", "KYTY_GPU_FULLSCREEN=1"])   // an external screen goes by its index, no corner, no percent
        XCTAssertEqual(LaunchPolicy.envWords(LaunchChoice(mode: .fullscreen), displays: two), ["NPS5_WINDOW_SCREEN=main", "KYTY_GPU_FULLSCREEN=1"])
    }
    func testScreenWordSemantics() {
        // external display that is the main one -> "main"; a second external -> its index in the OS list
        let extMain = DisplayInfo(id: 2, uuid: "UU-EXT", name: "DELL", isBuiltin: false, isMain: true, width: 1, height: 1, index: 0)
        let lap = DisplayInfo(id: 1, uuid: "UU-BUILTIN", name: "B", isBuiltin: true, isMain: false, width: 1, height: 1, index: 1)
        XCTAssertEqual(LaunchPolicy.screenWord("UU-EXT", displays: [extMain, lap]), "main")
        XCTAssertEqual(LaunchPolicy.screenWord("UU-BUILTIN", displays: [extMain, lap]), "builtin")
        XCTAssertEqual(LaunchPolicy.screenWord("UU-EXT2", displays: [builtin, ext, ext2]), "2")
        XCTAssertEqual(LaunchPolicy.screenWord("gone", displays: two), "main")
        XCTAssertEqual(LaunchPolicy.screenWord(nil, displays: []), "main")
    }
    func testPercentClamped() {
        XCTAssertEqual(LaunchChoice(percent: 5).percent, 33)
        XCTAssertEqual(LaunchChoice(percent: 500).percent, 100)
    }
    func testPlayArgumentsEndWithEnvWords() {
        let a = CommandBuilder.arguments(bundle: b, title: "PPSA28997", action: .play, override: GameOverride(game: "/g.pkg"),
                                         launch: LaunchChoice(mode: .window, displayUUID: "UU-BUILTIN", percent: 80), displays: two)
        XCTAssertEqual(Array(a.dropFirst()), ["PPSA28997", "--game", "/g.pkg", "--", "--env", "NPS5_WINDOW_SCREEN=builtin:center", "--env", "NPS5_WINDOW_PERCENT=80"])
        // only a play start gets words; other actions and callers without a choice are unchanged
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "P", action: .buildOnly, launch: .default, displays: two).last, "--build-only")
        XCTAssertEqual(CommandBuilder.arguments(bundle: b, title: "P", action: .play), [b.playURL.path, "P"])
    }
    func testResolve() {
        XCTAssertEqual(LaunchPolicy.resolve(GameOverride(), displays: two), .ask(.first))
        var o = GameOverride()
        LaunchPolicy.remember(LaunchChoice(mode: .fullscreen, displayUUID: "UU-EXT"), displays: two, in: &o)
        XCTAssertEqual(LaunchPolicy.resolve(o, displays: two), .launch(LaunchChoice(mode: .fullscreen, displayUUID: "UU-EXT")))
        XCTAssertEqual(LaunchPolicy.resolve(o, displays: two, forceAsk: true), .ask(.requested))   // Option-click / long-press
        var asked = o; asked.launchAsk = true
        XCTAssertEqual(LaunchPolicy.resolve(asked, displays: two), .ask(.requested))               // "Ask every time"
        XCTAssertEqual(LaunchPolicy.saved(asked), LaunchChoice(mode: .fullscreen, displayUUID: "UU-EXT"))   // and keeps the choice to prefill the sheet
    }
    func testMissingDisplayFallback() {
        var o = GameOverride()
        LaunchPolicy.remember(LaunchChoice(mode: .window, displayUUID: "UU-EXT", percent: 70), displays: two, in: &o)
        XCTAssertEqual(o.launchDisplayName, "DELL")
        // the external screen is unplugged but another one remains: ask again, naming it; the sheet is prefilled with the main screen
        XCTAssertEqual(LaunchPolicy.resolve(o, displays: [builtin, ext2]), .ask(.missingDisplay("DELL")))
        XCTAssertNil(LaunchPolicy.effective(o, displays: [builtin, ext2]).displayUUID)
        XCTAssertEqual(LaunchPolicy.effective(o, displays: [builtin, ext2]).percent, 70)
        // a single screen left: nothing to ask, the main screen, same size and mode
        XCTAssertEqual(LaunchPolicy.resolve(o, displays: [builtin]), .launch(LaunchChoice(mode: .window, displayUUID: nil, percent: 70)))
        // headless (no sheet possible): main screen
        XCTAssertEqual(LaunchPolicy.envWords(LaunchPolicy.effective(o, displays: [builtin, ext2]), displays: [builtin, ext2]), ["NPS5_WINDOW_SCREEN=main:center", "NPS5_WINDOW_PERCENT=70"])
    }
    func testSingleScreenSaveKeepsDisplayOfOtherSetup() {
        var o = GameOverride(launchDisplay: "UU-EXT", launchDisplayName: "DELL")
        LaunchPolicy.remember(LaunchChoice(mode: .window), displays: [builtin], in: &o)   // answered on a laptop alone: the external choice stays
        XCTAssertEqual(o.launchDisplay, "UU-EXT")
    }
    func testDraft() {
        var d = LaunchDraft(displays: two, start: nil)
        XCTAssertEqual(d.selected, 0); XCTAssertEqual(d.mode, .window); XCTAssertEqual(d.percent, 80); XCTAssertTrue(d.remember)
        d.cycleDisplay(1); XCTAssertEqual(d.choice.displayUUID, "UU-EXT")
        d.cycleDisplay(1); XCTAssertEqual(d.selected, 0)
        d.toggleMode(); XCTAssertEqual(d.choice.mode, .fullscreen)
        d.bumpPercent(-100); XCTAssertEqual(d.percent, 33); d.bumpPercent(500); XCTAssertEqual(d.percent, 100)
        let single = LaunchDraft(displays: [builtin], start: LaunchChoice(mode: .fullscreen, displayUUID: "UU-EXT"))
        XCTAssertFalse(single.multiple); XCTAssertNil(single.choice.displayUUID)
        let prefilled = LaunchDraft(displays: two, start: LaunchChoice(mode: .window, displayUUID: "UU-EXT", percent: 55))
        XCTAssertEqual(prefilled.selected, 1); XCTAssertEqual(prefilled.percent, 55)
    }
    func testPersistenceRoundTrip() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("launch-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: u) }
        var s = LauncherSettings(); var o = GameOverride()
        LaunchPolicy.remember(LaunchChoice(mode: .fullscreen, displayUUID: "UU-EXT"), displays: two, in: &o)
        o.launchAsk = true
        s.setOverride(o, bundle: s.currentBundle, title: "PPSA28997")
        try s.save(to: u)
        let r = LauncherSettings.load(from: u).override(bundle: s.currentBundle, title: "PPSA28997")
        XCTAssertEqual(r, o); XCTAssertEqual(r.launchMode, "fullscreen"); XCTAssertEqual(r.launchAsk, true)
        // an old file without the fields loads as "not asked yet"; the fields alone keep an override stored
        XCTAssertEqual(LaunchPolicy.resolve(GameOverride(game: "/g"), displays: two), .ask(.first))
        XCTAssertFalse(GameOverride(launchAsk: true).isEmpty)
    }
}
