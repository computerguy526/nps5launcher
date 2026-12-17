// What the scan means for the library: games found only elsewhere, which pack fits which bundle, which bundle can start an old app,
// and the one explicit way to bring a source into the bundle (a copy with a size and free-space check). Nothing here deletes or edits found items.
import Foundation

public enum ScanStore {
    public static func load(_ url: URL) -> ScanResult? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(ScanResult.self, from: d)
    }
    public static func save(_ r: ScanResult, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(r) { try? d.write(to: url, options: .atomic) }
    }
}

public enum PackFit: Equatable {
    case fits                      // made for the current bundle (pack.json bundle id = this bundle's)
    case otherBundle(String)       // made for another bundle we know (its label)
    case unknown                   // no bundle id, or one of a bundle we cannot see
}

public enum FoundMerge {
    /// Items that are not inside the current bundle's folder (its own games/, scratch/apps, out/packs are shown by the normal library).
    public static func isElsewhere(_ i: FoundItem, bundle: URL) -> Bool {
        let b = bundle.standardizedFileURL.path
        return !(i.path == b || i.path.hasPrefix(b + "/")) && i.ownerBundle != b
    }
    static let perGame: Set<FoundKind> = [.app, .pack, .source]

    /// Marks the titles that have something found elsewhere, and adds the games known only from the scan.
    public static func merge(_ titles: [Title], scan: ScanResult, bundle: URL) -> [Title] {
        var out = titles
        let names = bundleNames(scan)
        var byID: [String: [FoundItem]] = [:]
        for i in scan.items where perGame.contains(i.kind) && isElsewhere(i, bundle: bundle) { if let id = i.titleID { byID[id, default: []].append(i) } }
        for n in out.indices {
            if let items = byID[out[n].id] { apply(items, to: &out[n]) }
        }
        let have = Set(out.map(\.id))
        for (id, items) in byID.sorted(by: { $0.key < $1.key }) where !have.contains(id) {
            let name = names[id] ?? items.compactMap(\.name).first ?? id
            var t = Title(id: id, name: name)
            t.hasProfile = false
            apply(items, to: &t)
            out.append(t)
        }
        // working builds elsewhere become playable entries that run with their own bundle (nothing is copied)
        for n in out.indices where !out[n].built && out[n].runBundle == nil {
            if let items = byID[out[n].id], let (_, owner) = functionalBuild(items) {
                out[n].runBundle = owner.root.path
                out[n].hasProfile = true
            }
        }
        return out
    }
    /// The newest "functional" build among the found apps: its executable, the .<ID>.built marker and an owner bundle that can run it (has ./play and profiles).
    public static func functionalBuild(_ items: [FoundItem]) -> (FoundItem, PlayBundle)? {
        let fm = FileManager.default
        let good = items.filter { i in
            guard i.kind == .app, i.offline != true, let o = i.ownerBundle, let id = i.titleID else { return false }
            return fm.isExecutableFile(atPath: i.path + "/Contents/MacOS/nps5-title") && PlayBundle(root: URL(fileURLWithPath: o)).exists
                && fm.fileExists(atPath: o + "/scratch/apps/.\(id).built")
        }
        guard let best = good.max(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }), let o = best.ownerBundle else { return nil }
        return (best, PlayBundle(root: URL(fileURLWithPath: o)))
    }
    static func apply(_ items: [FoundItem], to t: inout Title) {
        t.found = items.count
        let online = items.filter { $0.offline != true }
        let first = online.first ?? items.first
        t.foundVolume = first?.volume
        t.foundOffline = online.isEmpty
    }
    /// title id -> name from every bundle's game.tsv (first one wins).
    public static func bundleNames(_ scan: ScanResult) -> [String: String] {
        var m: [String: String] = [:]
        for b in scan.items(.bundle) { for (k, v) in b.profiles ?? [:] where m[k] == nil { m[k] = v } }
        return m
    }

    public static func packFit(_ pack: FoundItem, currentBundleID: String?, scan: ScanResult) -> PackFit {
        guard let pb = pack.packBundleID, !pb.isEmpty else { return .unknown }
        if pb == currentBundleID { return .fits }
        if let other = scan.items(.bundle).first(where: { $0.bundleID == pb }) { return .otherBundle(other.version ?? (other.path as NSString).lastPathComponent) }
        return .unknown
    }

    /// The bundle that can start this app: the one whose scratch/apps holds it, when it is on disk and has ./play. nil = "needs its bundle".
    public static func playBundle(for app: FoundItem, scan: ScanResult) -> FoundItem? {
        guard app.kind == .app, let o = app.ownerBundle, app.offline != true else { return nil }
        let b = scan.items(.bundle).first { $0.path == o && $0.offline != true }
        guard let b, FileManager.default.isExecutableFile(atPath: b.path + "/play") || FileManager.default.fileExists(atPath: b.path + "/play") else { return nil }
        return b
    }
    /// "needs its bundle (v2.0 stack)": what to say for an app without a bundle.
    public static func needsBundleText(_ app: FoundItem) -> String {
        switch app.stack ?? .unknown {
        case .v2: return "needs its bundle (v2.x)"
        case .older: return "needs its bundle (older release)"
        case .unknown: return "needs its bundle"
        }
    }
}

/// "Copy into bundle": the only action that writes GBs, and only when the player asks. Checks the size against the free space first.
public enum CopyPlan {
    public struct Check: Equatable { public var size: Int64; public var free: Int64; public var destination: URL; public var exists: Bool
        public var enough: Bool { free > size + (2 << 30) }      // 2 GB of head room
    }
    public static func check(source: URL, bundle: PlayBundle) -> Check {
        let fm = FileManager.default
        var d: ObjCBool = false
        _ = fm.fileExists(atPath: source.path, isDirectory: &d)
        let size: Int64 = d.boolValue ? BuildScanner.treeSize(source, limit: 2_000_000) : ((try? fm.attributesOfItem(atPath: source.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let dest = bundle.root.appendingPathComponent("games").appendingPathComponent(source.lastPathComponent)
        let probe = fm.fileExists(atPath: bundle.root.appendingPathComponent("games").path) ? bundle.root.appendingPathComponent("games") : bundle.root
        let free = (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        return Check(size: size, free: free, destination: dest, exists: fm.fileExists(atPath: dest.path))
    }
    /// Copies (never overwrites). Throws when the destination exists or space is short.
    public static func perform(_ c: Check, source: URL) throws {
        guard !c.exists else { throw CocoaError(.fileWriteFileExists) }
        guard c.enough else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: c.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: c.destination)
    }
}

public extension PlayBundle {
    /// play's bundle_id(): the id a pack made here carries.
    var bundleID: String? { (try? Data(contentsOf: root.appendingPathComponent("VERSION.txt"))).map { BuildScanner.bundleID(versionTxt: $0) } }
}

/// The headless `--scan` summary: counts per kind and per game, the roots with their time, then one line per item.
public enum ScanReport {
    public static func size(_ b: Int64?) -> String { b.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "-" }
    public static func text(_ r: ScanResult, listItems: Bool = true) -> String {
        var o: [String] = []
        o.append(String(format: "scan: %d items in %.1f s (Spotlight hits %d, read %d, from cache %d)", r.items.count, r.seconds, r.spotlightHits, r.classified, r.reused))
        o.append("roots:")
        for s in r.roots { o.append(String(format: "  %-50@ %5d dirs %4d found %5.1f s%@%@", s.path as NSString, s.dirs, s.found, s.seconds, s.truncated ? "  (time budget reached)" : "", s.missing ? "  (not found)" : "")) }
        o.append("by kind: " + FoundKind.allCases.map { "\($0.label) \(r.items($0).count)" }.joined(separator: ", "))
        let names = FoundMerge.bundleNames(r)
        let ids = Set(r.items.compactMap(\.titleID)).sorted()
        if !ids.isEmpty { o.append("by game:") }
        for id in ids {
            let items = r.items(for: id)
            let name = names[id] ?? items.compactMap(\.name).first ?? ""
            o.append("  \(id)  \(name): " + [FoundKind.app, .pack, .source].map { k in "\(k.label.lowercased()) \(items.filter { $0.kind == k }.count)" }.joined(separator: ", "))
        }
        if listItems {
            o.append("items:")
            for i in r.items {
                let d = i.date.map { ISO8601DateFormatter().string(from: $0).prefix(10).description } ?? "-"
                o.append("  \(i.kind.rawValue)\t\(i.titleID ?? "-")\t\(i.version ?? "-")\t\(i.stack?.rawValue ?? "-")\t\(d)\t\(size(i.size))\t\(i.sourceForm ?? "")\t\(i.offline == true ? "OFFLINE " : "")\(i.place)")
            }
        }
        return o.joined(separator: "\n")
    }
}
