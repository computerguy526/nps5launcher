// The plain metadata entries of a PS5 / PS4 package: sce_sys/icon0.png, pic0/pic1/pic2.png, param.json. They sit in the package's outer
// entry table, outside the game's file system, and are not encrypted in the packages we have seen (the reader checks each entry's flag and
// the PNG signature, and skips anything else). Same layout as nativeps5's gamesrc.package_param:
//   PS5 "\x7FFIH": little-endian u64 at 0x58 = offset of the CNT header.   PS4 "\x7FCNT": the CNT header at 0.
//   CNT header (big-endian): entry count u32 at 0x10, entry table offset u32 at 0x18 (relative to the CNT header).
//   Entry (32 bytes, big-endian): id, name offset (in the entry-names entry, id 0x200), flags1 (bit 31 = encrypted), flags2, data offset, size.
// Only small reads at known offsets: a 10 GB package on a USB drive costs a few milliseconds.
import Foundation

public struct PkgEntry: Equatable {
    public let id: UInt32
    public let name: String
    public let offset: UInt64     // absolute, in the file
    public let size: UInt64
    public let encrypted: Bool
}

public enum PkgArt {
    static let fih: [UInt8] = [0x7F, 0x46, 0x49, 0x48], cnt: [UInt8] = [0x7F, 0x43, 0x4E, 0x54]
    static let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
    static let maxEntries = 4096
    public static let maxImage: UInt64 = 32 << 20
    /// Entry ids of the sce_sys images when the names entry is missing (PS4 / PS5 convention).
    static let knownIDs: [UInt32: String] = [0x1000: "param.sfo", 0x1006: "pic1.png", 0x1200: "icon0.png", 0x1220: "pic0.png", 0x2000: "param.json", 0x2040: "pic2.png"]

    public enum ReadError: Error, Equatable { case notAPackage, damaged(String) }

    public static func entries(_ url: URL) throws -> [PkgEntry] {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let fileSize = try h.seekToEnd()
        func read(_ off: UInt64, _ n: Int) throws -> [UInt8] {
            guard off + UInt64(n) <= fileSize else { throw ReadError.damaged("read past the end at \(off)") }
            try h.seek(toOffset: off)
            let d = try h.read(upToCount: n) ?? Data()
            guard d.count == n else { throw ReadError.damaged("short read at \(off)") }
            return [UInt8](d)
        }
        guard fileSize >= 0x100 else { throw ReadError.notAPackage }
        let head = try read(0, 0x100)
        var cntOff: UInt64 = 0
        if Array(head[0..<4]) == fih { cntOff = le64(head, 0x58) }
        else if Array(head[0..<4]) != cnt { throw ReadError.notAPackage }
        let c = try read(cntOff, 0x100)
        guard Array(c[0..<4]) == cnt else { throw ReadError.damaged("no CNT header at \(cntOff)") }
        let n = Int(be32(c, 0x10)), table = UInt64(be32(c, 0x18))
        guard n > 0, n <= maxEntries else { throw ReadError.damaged("entry count \(n)") }
        let t = try read(cntOff + table, 32 * n)
        let raw = (0..<n).map { i -> (UInt32, UInt32, UInt32, UInt64, UInt64) in
            let b = 32 * i
            return (be32(t, b), be32(t, b + 4), be32(t, b + 8), UInt64(be32(t, b + 16)), UInt64(be32(t, b + 20)))
        }
        var names: [UInt8] = []
        if let ne = raw.first(where: { $0.0 == 0x200 }), ne.4 < 1 << 20 { names = (try? read(cntOff + ne.3, Int(ne.4))) ?? [] }
        return raw.map { id, no, f1, off, size in
            var name = knownIDs[id] ?? ""
            if no > 0, Int(no) < names.count, let end = names[Int(no)...].firstIndex(of: 0) {
                let n = String(decoding: names[Int(no)..<end], as: UTF8.self)
                if !n.isEmpty { name = n }
            }
            return PkgEntry(id: id, name: name, offset: cntOff + off, size: size, encrypted: f1 & 0x8000_0000 != 0)
        }
    }

    /// A plain (not encrypted) entry's bytes, or nil.
    public static func data(_ url: URL, entry: PkgEntry, limit: UInt64 = maxImage) -> Data? {
        guard !entry.encrypted, entry.size > 0, entry.size <= limit, let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: entry.offset)) != nil, let d = try? h.read(upToCount: Int(entry.size)), d.count == Int(entry.size) else { return nil }
        return d
    }

    /// A PNG entry by name (icon0.png, pic1.png ...): nil when missing, encrypted or not a PNG.
    public static func png(_ url: URL, named: String, in list: [PkgEntry]) -> Data? {
        guard let e = list.first(where: { $0.name == named }), let d = data(url, entry: e), d.starts(with: png) else { return nil }
        return d
    }

    /// The title id from the package's own param.json (titleId), else from the CNT header's content id.
    public static func titleID(_ url: URL) -> String? {
        guard let list = try? entries(url) else { return nil }
        if let e = list.first(where: { $0.name == "param.json" }), let d = data(url, entry: e, limit: 1 << 20),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = o["titleId"] as? String, PlayBundle.isTitleID(t) { return t }
        return nil
    }

    /// Extracts icon0 and the key art into `dir` once per package version (size + mtime), returns what is there.
    /// front.png = icon0; backdrop.png = pic1, else pic0, else pic2 (pic1 is the game's background, pic0 its alternative).
    public static func extractArt(_ pkg: URL, to dir: URL) -> ArtSet {
        let fm = FileManager.default
        let front = dir.appendingPathComponent("front.png"), back = dir.appendingPathComponent("backdrop.png"), stampURL = dir.appendingPathComponent("pkg.stamp")
        let at = try? fm.attributesOfItem(atPath: pkg.path)
        let stamp = "\(pkg.path)\t\((at?[.size] as? NSNumber)?.int64Value ?? -1)\t\((at?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        func have() -> ArtSet { ArtSet(front: fm.fileExists(atPath: front.path) ? front : nil, backdrop: fm.fileExists(atPath: back.path) ? back : nil) }
        if (try? String(contentsOf: stampURL, encoding: .utf8)) == stamp { return have() }
        guard at != nil, let list = try? entries(pkg) else { return have() }   // the drive is gone: keep what was extracted before
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.removeItem(at: front); try? fm.removeItem(at: back)
        if let d = png(pkg, named: "icon0.png", in: list) { try? d.write(to: front, options: .atomic) }
        if let d = ["pic1.png", "pic0.png", "pic2.png"].lazy.compactMap({ png(pkg, named: $0, in: list) }).first { try? d.write(to: back, options: .atomic) }
        try? stamp.write(to: stampURL, atomically: true, encoding: .utf8)
        return have()
    }

    static func be32(_ b: [UInt8], _ o: Int) -> UInt32 { UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3]) }
    static func le64(_ b: [UInt8], _ o: Int) -> UInt64 { (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[o + $1]) << (8 * UInt64($1)) } }
}
