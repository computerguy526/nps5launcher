import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LauncherCore

/// Synthetic packages and frames (no game content).
enum Synth {
    /// A PNG of w x h: flat colour, or a checkerboard when `busy` (high contrast).
    static func png(_ w: Int, _ h: Int, grey: UInt8 = 128, busy: Bool = false) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for y in 0..<h { for x in 0..<w {
            let v: CGFloat = busy ? (((x / 4) + (y / 4)) % 2 == 0 ? 0.85 : 0.15) : CGFloat(grey) / 255
            ctx.setFillColor(CGColor(red: v, green: v, blue: v, alpha: 1)); ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
        } }
        let out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
        return out as Data
    }

    struct E { let id: UInt32; let name: String; let data: Data; var encrypted = false }

    /// "\x7FFIH" outer header pointing (LE u64 at 0x58) at a CNT header with a big-endian entry table and an entry-names entry (0x200).
    static func pkg(_ entries: [E], ps4: Bool = false) -> Data {
        let cntOff = ps4 ? 0 : 0x1000
        var names = Data([0]); var nameOff: [Int] = []
        for e in entries { nameOff.append(names.count); names += Data(e.name.utf8) + Data([0]) }
        let all = [E(id: 0x200, name: "", data: names)] + entries
        let tableRel = 0x100, dataRel0 = tableRel + 32 * all.count
        var blobs = Data(); var offs: [Int] = []
        for e in all { offs.append(dataRel0 + blobs.count); blobs += e.data; while blobs.count % 16 != 0 { blobs.append(0) } }
        func be(_ v: Int) -> Data { Data([UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)]) }
        var cnt = Data([0x7F, 0x43, 0x4E, 0x54]) + Data(repeating: 0, count: 0x0C) + be(all.count) + Data(repeating: 0, count: 4) + be(tableRel)
        cnt += Data(repeating: 0, count: 0x40 - cnt.count) + Data("EP0000-PPSA00042_00-SYNTHETIC000000".utf8)
        cnt += Data(repeating: 0, count: 0x100 - cnt.count)
        for (i, e) in all.enumerated() {
            cnt += be(Int(e.id)) + be(i == 0 ? 0 : nameOff[i - 1]) + be(e.encrypted ? Int(0x8000_0000) : 0) + be(0) + be(offs[i]) + be(e.data.count) + Data(repeating: 0, count: 8)
        }
        cnt += blobs
        if ps4 { return cnt }
        var fih = Data([0x7F, 0x46, 0x49, 0x48]) + Data(repeating: 0, count: 0x54)
        fih += Data((0..<8).map { UInt8(UInt64(cntOff) >> (8 * UInt64($0)) & 0xff) })
        fih += Data(repeating: 0, count: cntOff - fih.count)
        return fih + cnt
    }
}

final class PkgArtTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-art-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testEntriesAndPlainImages() throws {
        let icon = Synth.png(8, 8, grey: 200), pic = Synth.png(16, 9, grey: 60)
        let u = dir.appendingPathComponent("any-name.pkg")
        try Synth.pkg([.init(id: 0x1200, name: "icon0.png", data: icon), .init(id: 0x1006, name: "pic1.png", data: pic),
                       .init(id: 0x2000, name: "param.json", data: Data(#"{"titleId": "PPSA00042"}"#.utf8)),
                       .init(id: 0x2021, name: "trophy2/npbind.dat", data: Data([1, 2, 3]), encrypted: true)]).write(to: u)
        let list = try PkgArt.entries(u)
        XCTAssertEqual(list.map(\.name), ["", "icon0.png", "pic1.png", "param.json", "trophy2/npbind.dat"])
        XCTAssertEqual(list.last?.encrypted, true)
        XCTAssertEqual(PkgArt.png(u, named: "icon0.png", in: list), icon)
        XCTAssertEqual(PkgArt.png(u, named: "pic1.png", in: list), pic)
        XCTAssertNil(PkgArt.png(u, named: "pic0.png", in: list))
        XCTAssertNil(PkgArt.data(u, entry: list.last!))                  // encrypted: never returned
        XCTAssertEqual(PkgArt.titleID(u), "PPSA00042")
    }

    func testPS4LayoutAndKnownIDsWithoutNames() throws {
        let icon = Synth.png(4, 4)
        let u = dir.appendingPathComponent("ps4.pkg")
        try Synth.pkg([.init(id: 0x1200, name: "", data: icon)], ps4: true).write(to: u)
        let list = try PkgArt.entries(u)
        XCTAssertEqual(list.first { $0.id == 0x1200 }?.name, "icon0.png")    // the id convention names it
        XCTAssertEqual(PkgArt.png(u, named: "icon0.png", in: list), icon)
    }

    func testEncryptedOrNonPNGIsSkipped() throws {
        let u = dir.appendingPathComponent("enc.pkg")
        try Synth.pkg([.init(id: 0x1200, name: "icon0.png", data: Synth.png(4, 4), encrypted: true),
                       .init(id: 0x1006, name: "pic1.png", data: Data("not a png".utf8))]).write(to: u)
        let art = PkgArt.extractArt(u, to: dir.appendingPathComponent("out"))
        XCTAssertNil(art.front); XCTAssertNil(art.backdrop)
    }

    func testNotAPackageOrCutShort() throws {
        let a = dir.appendingPathComponent("a.pkg"); try Data(repeating: 7, count: 300).write(to: a)
        XCTAssertThrowsError(try PkgArt.entries(a)) { XCTAssertEqual($0 as? PkgArt.ReadError, .notAPackage) }
        let full = Synth.pkg([.init(id: 0x1200, name: "icon0.png", data: Synth.png(4, 4))])
        let b = dir.appendingPathComponent("b.pkg"); try full.prefix(0x1080).write(to: b)     // the table is cut off
        XCTAssertThrowsError(try PkgArt.entries(b))
        XCTAssertNil(PkgArt.titleID(b))
    }

    func testExtractOncePerPackageVersionAndPic0Fallback() throws {
        let u = dir.appendingPathComponent("g.pkg"), out = dir.appendingPathComponent("cache")
        try Synth.pkg([.init(id: 0x1200, name: "icon0.png", data: Synth.png(4, 4)), .init(id: 0x1220, name: "pic0.png", data: Synth.png(8, 4))]).write(to: u)
        let a = PkgArt.extractArt(u, to: out)
        XCTAssertEqual(a.front?.lastPathComponent, "front.png"); XCTAssertEqual(a.backdrop?.lastPathComponent, "backdrop.png")
        try FileManager.default.removeItem(at: a.front!)               // same stamp: not extracted again
        XCTAssertNil(PkgArt.extractArt(u, to: out).front)
        try FileManager.default.removeItem(at: u)                      // the drive is gone: what was extracted stays
        XCTAssertNotNil(PkgArt.extractArt(u, to: out).backdrop)
    }

    func testFindGameByPackageParam() throws {
        let f = try FixtureBundle()
        try Synth.pkg([.init(id: 0x2000, name: "param.json", data: Data(#"{"titleId": "PPSA00042"}"#.utf8))]).write(to: f.root.appendingPathComponent("games/renamed.pkg"))
        XCTAssertEqual(f.bundle.findGame("PPSA00042", volumes: f.volumes)?.url.lastPathComponent, "renamed.pkg")
    }
}

final class FrameArtTests: XCTestCase {
    func testPicksAContrastyMidRunFrameAndCrops() throws {
        let f = try FixtureBundle()
        let frames = "scratch/runs/PPSA00001/release_play_m5_1216_100000/frames"
        try f.mkdir(frames)
        for i in 0..<20 {   // black loading frames, one busy frame mid-run, flat grey otherwise
            let d = i == 11 ? Synth.png(32, 18, busy: true) : Synth.png(32, 18, grey: i < 6 ? 0 : 90)
            try d.write(to: f.root.appendingPathComponent("\(frames)/frame_\(String(format: "%03d", i)).png"))
        }
        try f.mkdir("scratch/runs/PPSA00001/m5test_newer/frames")        // a newer test run: the player run still wins
        try Synth.png(32, 18).write(to: f.root.appendingPathComponent("scratch/runs/PPSA00001/m5test_newer/frames/frame_000.png"))
        let fs = FrameArt.frames(bundle: f.bundle, title: "PPSA00001")
        XCTAssertEqual(fs.count, 20)
        XCTAssertEqual(FrameArt.pick(fs, samples: 12)?.lastPathComponent, "frame_011.png")
        let out = f.root.appendingPathComponent("cover.png")
        XCTAssertTrue(FrameArt.write(fs[11], crop: .square, to: out))
        let img = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(out as CFURL, nil)!, 0, nil)!
        XCTAssertEqual(img.width, 18); XCTAssertEqual(img.height, 18)
        XCTAssertNil(FrameArt.pick([]))
        XCTAssertTrue(FrameArt.frames(bundle: f.bundle, title: "PPSA00099").isEmpty)
    }

    func testResolveOrder() throws {
        let f = try FixtureBundle()
        let cache = f.root.deletingLastPathComponent().appendingPathComponent("cache")
        try f.profile("PPSA00042", name: "Synthetic")
        try Synth.pkg([.init(id: 0x1200, name: "icon0.png", data: Synth.png(4, 4))]).write(to: f.root.appendingPathComponent("games/PPSA00042.pkg"))
        try f.mkdir("scratch/runs/PPSA00042/release_play_x/frames")
        try Synth.png(32, 18, busy: true).write(to: f.root.appendingPathComponent("scratch/runs/PPSA00042/release_play_x/frames/frame_000.png"))
        let t = f.bundle.title("PPSA00042", name: "Synthetic", volumes: f.volumes)
        let r = ArtLocator.resolve(bundle: f.bundle, title: t, cache: cache)
        XCTAssertEqual(r.sources, ["icon0 (package)", "frame (last run)"])   // no key art in the package: a run frame is the backdrop
        XCTAssertNotNil(r.art.front); XCTAssertEqual(r.art.backdrop?.lastPathComponent, "frame-backdrop.png")
        // a game folder's own art comes first
        try f.dump("games/PPSA00043", titleID: "PPSA00043"); try Synth.png(4, 4).write(to: f.root.appendingPathComponent("games/PPSA00043/sce_sys/pic1.png"))
        let d = ArtLocator.resolve(bundle: f.bundle, title: f.bundle.title("PPSA00043", name: "D", volumes: f.volumes), cache: cache)
        XCTAssertEqual(d.sources, ["key art (game folder)"])
    }
}
