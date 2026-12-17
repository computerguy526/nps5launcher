// The launcher is versioned on its own and declares which nativeps5 bundles it was made and tested with (the "base").
// The record is baked into the app (shown in About, checked at start) and shipped beside it as compat.json (`nps5launcher --compat` prints it).
// A new base release = edit `Compat.current` (and VERSION), run the tests, package again. The bundle itself is never touched.
import Foundation

/// A nativeps5 bundle version as the bundle's VERSION.txt names it: "rel20b" = v2.0, build b; or a plain "v1.5.3".
public struct BaseVersion: Comparable, Equatable, Codable, CustomStringConvertible {
    public var major: Int, minor: Int, patch: Int
    public var build: Int      // 0 = none, 1 = "a", 2 = "b", ...
    public init(_ major: Int, _ minor: Int, patch: Int = 0, build: Int = 0) { self.major = major; self.minor = minor; self.patch = patch; self.build = build }

    public static func < (a: BaseVersion, b: BaseVersion) -> Bool {
        (a.major, a.minor, a.patch, a.build) < (b.major, b.minor, b.patch, b.build)
    }
    public var description: String {
        let letter = build > 0 ? String(UnicodeScalar(UInt8(96 + build))) : ""
        return "v\(major).\(minor)" + (patch > 0 ? ".\(patch)" : "") + (build > 0 ? " rel\(major)\(minor)\(letter)" : "")
    }

    /// "v2.0 rel20b", "rel20b", "v1.5.3" -> a version; nil when there is nothing recognisable.
    public static func parse(_ text: String) -> BaseVersion? {
        if let m = firstMatch("rel([0-9])([0-9])([a-z]?)", in: text), m.count >= 3 {
            let b = m.count > 3 ? m[3].unicodeScalars.first.map { Int($0.value) - 96 } ?? 0 : 0
            return BaseVersion(Int(m[1])!, Int(m[2])!, build: max(0, b))
        }
        if let m = firstMatch("v?([0-9]+)\\.([0-9]+)(?:\\.([0-9]+))?", in: text) {
            return BaseVersion(Int(m[1])!, Int(m[2])!, patch: m.count > 3 ? Int(m[3]) ?? 0 : 0)
        }
        return nil
    }
    private static func firstMatch(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
}

public enum CompatVerdict: Equatable {
    case exact(String)        // the bundle's id is one this launcher was tested with
    case compatible(BaseVersion)   // version inside min...max
    case tooOld(BaseVersion)
    case tooNew(BaseVersion)
    case unknown              // no readable VERSION.txt

    public var ok: Bool { switch self { case .exact, .compatible: return true; default: return false } }
}

public struct Compat: Codable, Equatable {
    public var product: String
    public var launcherVersion: String
    public var baseName: String
    public var baseMin: String          // "v2.0 rel20b"
    public var baseMax: String
    public var bundleIds: [String]      // first 16 hex of shasum(VERSION.txt): the id `play --pack` stamps on packs

    /// The one record. v2.0 rel20b = the bundle nps5-v20rel-43c1afa-7d1268de-rel20b-pk1 (VERSION.txt shasum 10e19400f60ea025).
    public static let current = Compat(product: "nps5launcher", launcherVersion: "1.0.0", baseName: "nativeps5",
                                       baseMin: "v2.0 rel20b", baseMax: "v2.0 rel20b", bundleIds: ["10e19400f60ea025"])

    public var min: BaseVersion { BaseVersion.parse(baseMin) ?? BaseVersion(0, 0) }
    public var max: BaseVersion { BaseVersion.parse(baseMax) ?? BaseVersion(99, 0) }
    public var summary: String { baseMin == baseMax ? "\(baseName) \(baseMin)" : "\(baseName) \(baseMin) to \(baseMax)" }

    public var json: String {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: (try? e.encode(self)) ?? Data(), as: UTF8.self)
    }

    /// The bundle's id as `play --pack` computes it: `cat VERSION.txt | shasum | cut -c1-16`.
    public static func bundleID(of root: URL) -> String? {
        guard let d = try? Data(contentsOf: root.appendingPathComponent("VERSION.txt")) else { return nil }
        return SHA1.hex(d).prefix(16).description
    }

    public func check(bundle root: URL) -> CompatVerdict {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("VERSION.txt")) else { return .unknown }
        if bundleIds.contains(String(SHA1.hex(data).prefix(16))) { return .exact(baseMin) }
        let text = String(decoding: data, as: UTF8.self)
        guard let v = BaseVersion.parse(text) else { return .unknown }
        if v < min { return .tooOld(v) }
        if v > max { return .tooNew(v) }
        return .compatible(v)
    }

    /// Plain words for the player.
    public func message(_ v: CompatVerdict) -> String {
        switch v {
        case .exact: return "This is the nativeps5 version this launcher was made for."
        case .compatible(let b): return "nativeps5 \(b) works with this launcher."
        case .tooOld(let b): return "Your nativeps5 is older (\(b)) than this launcher supports (\(summary)). Install the newer nativeps5, or use an older launcher."
        case .tooNew(let b): return "Your nativeps5 is newer (\(b)) than this launcher was tested with (\(summary)). It may still work; look for a newer launcher."
        case .unknown: return "This launcher could not tell which nativeps5 version that folder is (no VERSION.txt). It was made for \(summary)."
        }
    }
}

/// SHA-1 for the bundle id (CryptoKit's Insecure.SHA1; `shasum` with no -a is SHA-1).
import CryptoKit
enum SHA1 {
    static func hex(_ d: Data) -> String { Insecure.SHA1.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}
