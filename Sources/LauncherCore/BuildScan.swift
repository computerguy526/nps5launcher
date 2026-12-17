// Finds nativeps5 bundles, built game apps, packs, game sources and older release folders on this Mac and on mounted drives. READ ONLY:
// the scanner lists folders and reads small files (Info.plist, pack.json, a package header); it never writes, runs or deletes anything it finds.
//   1. Spotlight (mdfind): apps with CFBundleIdentifier com.nativeps5.*, nps5-pack-*.zip, *.pkg with a PPSA/CUSA name. Fast, but external
//      (exFAT) drives are often not indexed, and a result is only a candidate: it is checked by the same classifier as the scan.
//   2. A bounded scan (depth <= maxDepth, a time budget per root, skip rules) of the key roots: every mounted volume, ~/nativeps5*, ~/Applications,
//      /Applications, ~/Downloads, ~/Desktop, /Users/Shared, the bundles in the settings, and the folders the player added.
// Results are cached (JSON) with each item's mtime: a rescan re-reads only what changed, and items on a drive that is not mounted stay listed.
import Foundation
import CryptoKit

public enum FoundKind: String, Codable, CaseIterable {
    case bundle, app, pack, source, oldRelease
    public var label: String {
        switch self {
        case .bundle: return "Bundle"
        case .app: return "Built app"
        case .pack: return "Pack"
        case .source: return "Game source"
        case .oldRelease: return "Older release"
        }
    }
}

public enum BuildStack: String, Codable {
    case v2, older, unknown
    public var label: String {
        switch self {
        case .v2: return "v2.0 stack (psm / Keel)"
        case .older: return "older stack (Vulkan / KK)"
        case .unknown: return "stack unknown"
        }
    }
}

public struct FoundItem: Codable, Equatable, Hashable, Identifiable {
    public var path: String
    public var kind: FoundKind
    public var titleID: String?
    public var name: String?
    public var version: String?          // bundle / old release: "v2.0 (rel20b)"; app: the game's version; source: nil
    public var stack: BuildStack?
    public var date: Date?               // app: when built; pack: when made; pkg / dump: file date
    public var size: Int64?
    public var mtime: Double             // the path's own modification time: the cache key
    public var ownerBundle: String?      // app / pack / source inside a bundle: that bundle's folder
    public var bundleID: String?         // bundle: first 16 hex of sha1(VERSION.txt), the id play --pack writes into pack.json
    public var packBundleID: String?     // pack: the bundle id it was made for
    public var sourceForm: String?       // "pkg" | "dump"
    public var profiles: [String: String]?   // bundle: title id -> name (game.tsv)
    public var offline: Bool?            // its drive is not mounted now (kept from the cache)
    public var id: String { kind.rawValue + ":" + path }

    public init(path: String, kind: FoundKind) { self.path = path; self.kind = kind; mtime = 0 }

    /// "/Volumes/ExampleDrive/x" -> "ExampleDrive"; nil for the internal disk.
    public var volume: String? { Self.volumeName(path) }
    public static func volumeName(_ p: String) -> String? {
        let c = p.split(separator: "/", omittingEmptySubsequences: true)
        return c.count >= 2 && c[0] == "Volumes" ? String(c[1]) : nil
    }
    /// A readable place: "ExampleDrive ▸ ps5/PPSA21567/x.pkg" or "~/Downloads/x".
    public var place: String {
        if let v = volume {
            let rest = path.split(separator: "/").dropFirst(2).joined(separator: "/")
            return rest.isEmpty ? v : "\(v) ▸ \(rest)"
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }
    public var url: URL { URL(fileURLWithPath: path) }
}

public struct ScanRoot: Codable, Equatable, Hashable {
    public enum Origin: String, Codable { case automatic, user, bundle }
    public var path: String
    public var origin: Origin
    public var enabled: Bool
    public var label: String?
    public init(path: String, origin: Origin = .automatic, enabled: Bool = true, label: String? = nil) { self.path = path; self.origin = origin; self.enabled = enabled; self.label = label }
}

public struct RootStat: Codable, Equatable {
    public var path: String
    public var dirs = 0
    public var found = 0
    public var seconds = 0.0
    public var truncated = false      // the time budget ended the walk
    public var missing = false
}

public struct ScanResult: Codable, Equatable {
    public var items: [FoundItem] = []
    public var scannedAt = Date()
    public var seconds = 0.0
    public var roots: [RootStat] = []
    public var spotlightHits = 0
    public var reused = 0             // items taken from the cache (unchanged mtime)
    public var classified = 0         // items read afresh
    public init() {}
    public func items(_ kind: FoundKind) -> [FoundItem] { items.filter { $0.kind == kind } }
    public func items(for id: String) -> [FoundItem] { items.filter { $0.titleID == id } }
}

public struct ScanOptions {
    public var maxDepth = 4
    public var rootBudget: TimeInterval = 25
    public var maxEntriesPerDir = 4000
    public var useSpotlight = true
    public var spotlightTimeout: TimeInterval = 12
    public var skipNames: Set<String> = [".git", "node_modules", "Library", ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd", "$RECYCLE.BIN",
        "System Volume Information", "__pycache__", ".venv", "venv", ".build", "DerivedData", "Pods", "Caches", ".cache", "CrossOver", "CXPBottles",
        "Parallels", "runs", "frames", "scratch", ".npm", ".cargo", ".rustup", ".gradle", "site-packages", "Photos Library.photoslibrary"]
    public var skipSuffixes = [".sparsebundle", ".photoslibrary", ".xcodeproj", ".framework", ".bundle", ".dSYM", ".lproj"]
    public init() {}
}

public enum ScanRoots {
    /// The roots scanned by default. `home` and `volumes` are parameters so tests use fixtures.
    public static func automatic(home: URL = FileManager.default.homeDirectoryForCurrentUser, volumes: URL = URL(fileURLWithPath: "/Volumes"),
                                 extra: [String] = [], user: [ScanRoot] = [], off: Set<String> = []) -> [ScanRoot] {
        let fm = FileManager.default
        func isDir(_ u: URL) -> Bool {
            guard let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
            return v.isDirectory == true && v.isSymbolicLink != true
        }
        var out: [ScanRoot] = []
        func add(_ p: String, _ o: ScanRoot.Origin, _ label: String? = nil) {
            let std = URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL.path
            guard !out.contains(where: { $0.path == std }) else { return }
            out.append(ScanRoot(path: std, origin: o, enabled: !off.contains(std), label: label))
        }
        for v in ((try? fm.contentsOfDirectory(atPath: volumes.path)) ?? []).sorted() where !v.hasPrefix(".") && !v.hasPrefix("com.apple.TimeMachine") {
            let u = volumes.appendingPathComponent(v); if isDir(u) { add(u.path, .automatic, v) }
        }
        for e in ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).sorted() where e.lowercased().hasPrefix("nativeps5") || e.lowercased().hasPrefix("nps5") {
            let u = home.appendingPathComponent(e); if isDir(u) { add(u.path, .automatic) }
        }
        for rel in ["Applications", "Downloads", "Desktop"] { let u = home.appendingPathComponent(rel); if isDir(u) { add(u.path, .automatic) } }
        for p in ["/Applications", "/Users/Shared"] where isDir(URL(fileURLWithPath: p)) && home.path.hasPrefix("/Users") { add(p, .automatic) }
        for b in extra { add(b, .bundle) }
        for r in user { add(r.path, .user, r.label); if let i = out.firstIndex(where: { $0.path == URL(fileURLWithPath: (r.path as NSString).expandingTildeInPath).standardizedFileURL.path }) { out[i].enabled = r.enabled } }
        return out
    }
}

public final class BuildScanner {
    let fm = FileManager.default
    let opts: ScanOptions
    let spotlight: (String) -> [String]
    public init(options: ScanOptions = ScanOptions(), spotlight: ((String) -> [String])? = nil) {
        opts = options
        self.spotlight = spotlight ?? { Spotlight.mdfind($0, timeout: options.spotlightTimeout) }
    }

    public static let spotlightQueries = [
        "kMDItemCFBundleIdentifier == 'com.nativeps5.*'",
        "kMDItemFSName == 'nps5-pack-*.zip'c",
        "kMDItemFSName == '*.pkg'c && (kMDItemFSName == '*PPSA*'c || kMDItemFSName == '*CUSA*'c)",
    ]

    // MARK: scan

    public func scan(roots: [ScanRoot], cache: [FoundItem] = [], progress: ((String) -> Void)? = nil, isCancelled: @escaping () -> Bool = { false }) -> ScanResult {
        let t0 = Date()
        let lock = NSLock()
        var found: [String: FoundItem] = [:]
        var stats: [RootStat] = []
        var reused = 0, classified = 0
        let cached = Dictionary(cache.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func add(_ i: FoundItem, wasReused: Bool) {
            lock.lock(); defer { lock.unlock() }
            if found[i.id] == nil { found[i.id] = i; if wasReused { reused += 1 } else { classified += 1 } }
        }
        let ctx = Ctx(scanner: self, cached: cached, sink: { add($0, wasReused: $1) }, isCancelled: isCancelled)
        let active = roots.filter { $0.enabled }
        // 1: Spotlight candidates (cheap, run first so a slow drive cannot hide them)
        var hits = 0
        if opts.useSpotlight {
            progress?("Spotlight")
            for q in Self.spotlightQueries where !isCancelled() {
                for p in spotlight(q) { hits += 1; classifyCandidate(URL(fileURLWithPath: p), ctx) }
            }
        }
        // 2: the bounded walk, every root in parallel (they are different folders or drives)
        let list = Array(active)
        DispatchQueue.concurrentPerform(iterations: list.count) { n in
            let r = list[n]
            let rs = self.walkRoot(r, ctx, progress: progress)
            lock.lock(); stats.append(rs); lock.unlock()
        }
        var res = ScanResult()
        res.items = Array(found.values)
        // 3: keep cached items that this scan could not see: their drive is not mounted, or the walk ran out of time before it got there
        let truncated = stats.filter { $0.truncated }.map { $0.path }
        for c in cache where found[c.id] == nil {
            var k = c
            if let v = c.volume, !fm.fileExists(atPath: "/Volumes/\(v)") { k.offline = true; res.items.append(k) }
            else if fm.fileExists(atPath: c.path), truncated.contains(where: { c.path.hasPrefix($0 + "/") }) { res.items.append(k) }
        }
        res.items.sort { ($0.kind.rawValue, $0.titleID ?? "", $0.path) < ($1.kind.rawValue, $1.titleID ?? "", $1.path) }
        res.roots = stats.sorted { $0.path < $1.path }
        res.spotlightHits = hits; res.reused = reused; res.classified = classified
        res.scannedAt = Date(); res.seconds = Date().timeIntervalSince(t0)
        return res
    }

    struct Ctx {
        let scanner: BuildScanner
        let cached: [String: FoundItem]
        let sink: (FoundItem, Bool) -> Void
        let isCancelled: () -> Bool
        func add(_ i: FoundItem) { sink(i, false) }
        func add(_ h: Hit?) { if let h { sink(h.item, h.reused) } }
    }

    func skip(_ name: String) -> Bool { opts.skipNames.contains(name) || opts.skipSuffixes.contains { name.hasSuffix($0) } }

    func walkRoot(_ r: ScanRoot, _ ctx: Ctx, progress: ((String) -> Void)?) -> RootStat {
        var st = RootStat(path: r.path)
        let t0 = Date(), deadline = t0.addingTimeInterval(opts.rootBudget)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: r.path, isDirectory: &isDir), isDir.boolValue else { st.missing = true; return st }
        progress?((r.path as NSString).abbreviatingWithTildeInPath)
        var count = 0
        func visit(_ dir: URL, _ depth: Int) {
            if ctx.isCancelled() { return }
            if Date() > deadline { st.truncated = true; return }
            st.dirs += 1
            // a folder that is itself a bundle / old release / dump is recorded and not entered
            if let b = classifyBundle(dir) { ctx.add(b); count += 1; scanBundleExtras(dir, ctx, &count); return }
            if let d = classifyDump(dir, ctx) { ctx.add(d); count += 1; return }
            if let o = classifyOldRelease(dir) { ctx.add(o); count += 1 }
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for name in names.sorted().prefix(opts.maxEntriesPerDir) {
                if name.hasPrefix(".") && name != ".build" && !name.hasPrefix("._") { if skip(name) { continue } }
                if name.hasPrefix("._") { continue }
                let u = dir.appendingPathComponent(name)
                guard let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true {
                    if name.hasSuffix(".app") { if let a = classifyApp(u, ctx) { ctx.add(a); count += 1 }; continue }
                    if skip(name) || depth >= opts.maxDepth { continue }
                    visit(u, depth + 1)
                } else if v.isRegularFile == true {
                    if let f = classifyFile(u, ctx) { ctx.add(f); count += 1 }
                }
            }
        }
        visit(URL(fileURLWithPath: r.path), 0)
        st.found = count
        st.seconds = Date().timeIntervalSince(t0)
        return st
    }

    /// A bundle's own apps, packs and games: found by name, not by walking its scratch folder.
    func scanBundleExtras(_ root: URL, _ ctx: Ctx, _ count: inout Int) {
        let owner = root.standardizedFileURL.path
        func put(_ h: Hit?) { guard var h else { return }; h.item.ownerBundle = owner; ctx.add(h); count += 1 }
        let apps = root.appendingPathComponent("scratch/apps")
        for e in ((try? fm.contentsOfDirectory(atPath: apps.path)) ?? []).sorted() where e.hasSuffix(".app") { put(classifyApp(apps.appendingPathComponent(e), ctx)) }
        let packs = root.appendingPathComponent("out/packs")
        for e in ((try? fm.contentsOfDirectory(atPath: packs.path)) ?? []).sorted() where Self.isPackName(e) { put(classifyFile(packs.appendingPathComponent(e), ctx)) }
        let games = root.appendingPathComponent("games")
        for e in ((try? fm.contentsOfDirectory(atPath: games.path)) ?? []).sorted() where !e.hasPrefix(".") && !e.uppercased().hasPrefix("DLC") {
            let u = games.appendingPathComponent(e)
            var d: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &d) else { continue }
            put(d.boolValue ? classifyDump(u, ctx) : classifyFile(u, ctx))
        }
    }

    /// A Spotlight hit: the same classifiers as the walk. An app inside a bundle's scratch/apps also brings its bundle.
    func classifyCandidate(_ u: URL, _ ctx: Ctx) {
        let p = u.path
        guard fm.fileExists(atPath: p), !p.contains("/Library/"), !p.contains("/.Trash"),
              !p.split(separator: "/").contains(where: { [".git", "node_modules", "Library", ".Trash", "$RECYCLE.BIN"].contains(String($0)) }) else { return }
        if u.pathExtension == "app" {
            if let a = classifyApp(u, ctx) {
                ctx.add(a)
                if let o = a.item.ownerBundle, let b = classifyBundle(URL(fileURLWithPath: o)) { ctx.add(b) }
            }
        } else if let f = classifyFile(u, ctx) { ctx.add(f) }
    }

    // MARK: classifiers

    static func isPackName(_ n: String) -> Bool { n.hasPrefix("nps5-pack-") && n.hasSuffix(".zip") }

    func mtime(_ u: URL) -> Double { ((try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0 }
    func isFile(_ rel: String, in dir: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: dir.appendingPathComponent(rel).path, isDirectory: &d) && !d.boolValue }
    func isDirectory(_ rel: String, in dir: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: dir.appendingPathComponent(rel).path, isDirectory: &d) && d.boolValue }
    func head(_ u: URL, _ n: Int = 4096) -> String {
        guard let h = try? FileHandle(forReadingFrom: u) else { return "" }
        defer { try? h.close() }
        return String(decoding: (try? h.read(upToCount: n)) ?? Data(), as: UTF8.self)
    }

    /// A folder with ./play and nativeps5/games/<ID>/game.tsv.
    public func classifyBundle(_ dir: URL) -> FoundItem? {
        guard isFile("play", in: dir), isDirectory("nativeps5/games", in: dir) else { return nil }
        var i = FoundItem(path: dir.standardizedFileURL.path, kind: .bundle)
        i.mtime = mtime(dir)
        let bundle = PlayBundle(root: dir)
        i.profiles = Dictionary(uniqueKeysWithValues: bundle.profiles().map { ($0.id, $0.name) })
        let texts = ["VERSION.txt", "MANIFEST.txt", "README-M5.md", "README.md"].map { head(dir.appendingPathComponent($0)) } + [head(dir.appendingPathComponent("play"), 2048)]
        let v = Self.bundleVersion(texts: texts, folderName: dir.lastPathComponent)
        i.version = v.label
        if let m = v.major { i.stack = m >= 2 ? .v2 : .older }
        else if isFile("kyty/build-arm64/keel_gpu.dylib", in: dir) { i.stack = .v2 } else { i.stack = .unknown }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("VERSION.txt")) { i.bundleID = Self.bundleID(versionTxt: d) }
        i.date = (try? fm.attributesOfItem(atPath: dir.appendingPathComponent("play").path))?[.modificationDate] as? Date
        return i
    }

    /// play's bundle_id(): the first 16 hex of shasum (sha1) of VERSION.txt. pack.json "bundle" carries it.
    public static func bundleID(versionTxt: Data) -> String {
        Insecure.SHA1.hash(data: versionTxt).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    /// "v2.0 (rel20b)": the release number from the README / VERSION texts, then the build tag; the folder name when the texts say nothing.
    public static func bundleVersion(texts: [String], folderName: String) -> (label: String?, major: Int?) {
        func first(_ pattern: String, _ ts: [String]) -> String? {
            let re = try! NSRegularExpression(pattern: pattern)
            for t in ts { if let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) { return String(t[r]) } }
            return nil
        }
        let ver = first(#"\bv\d+\.\d+(\.\d+)?"#, texts.map { String($0.prefix(600)) }) ?? first(#"(?<=[-_ ])v?\d+\.\d+(\.\d+)?"#, [folderName]).map { $0.hasPrefix("v") ? $0 : "v" + $0 }
        let tag = first(#"\brel\d+[a-z]*(-pk\d+)?"#, texts) ?? first(#"\brc\d*\b"#, [folderName])
        let label = [ver, tag.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        let major = ver.flatMap { Int($0.dropFirst().split(separator: ".").first ?? "") }
        return (label.isEmpty ? nil : label, major)
    }

    /// A release folder of the older kind: a play.sh (or the transport's play-m5.sh) beside bin/, kyty/, nativeps5/ or a VERSION file.
    func classifyOldRelease(_ dir: URL) -> FoundItem? {
        guard isFile("play.sh", in: dir) || isFile("play-m5.sh", in: dir) else { return nil }
        let markers = ["bin", "kyty", "nativeps5", "ps5recomp", "deps"].contains { isDirectory($0, in: dir) }
            || ["VERSION.txt", "MANIFEST.txt", "START-HERE.txt", "README-M5.md"].contains { isFile($0, in: dir) }
        guard markers else { return nil }
        var i = FoundItem(path: dir.standardizedFileURL.path, kind: .oldRelease)
        i.mtime = mtime(dir)
        let texts = ["VERSION.txt", "MANIFEST.txt", "README-M5.md", "README.md", "START-HERE.txt"].map { head(dir.appendingPathComponent($0)) }
        let v = Self.bundleVersion(texts: texts, folderName: dir.lastPathComponent)
        i.version = v.label
        i.stack = v.major.map { $0 >= 2 ? .v2 : .older } ?? .unknown
        i.date = (try? fm.attributesOfItem(atPath: dir.path))?[.modificationDate] as? Date
        return i
    }

    /// Built app: Info.plist CFBundleIdentifier com.nativeps5.<ID> and Contents/MacOS/nps5-title.
    func classifyApp(_ app: URL, _ ctx: Ctx) -> Hit? {
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        guard let d = try? Data(contentsOf: plistURL), let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
              let bid = p["CFBundleIdentifier"] as? String, bid.hasPrefix("com.nativeps5."),
              fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/nps5-title").path) else { return nil }
        let id = String(bid.dropFirst("com.nativeps5.".count))
        guard ScanIDs.isTitleID(id) else { return nil }
        let path = app.standardizedFileURL.path
        let m = mtime(app)
        if let c = ctx.cached["app:" + path], c.mtime == m { var r = c; r.offline = nil; return Hit(item: r, reused: true) }
        var i = FoundItem(path: path, kind: .app)
        i.titleID = id; i.mtime = m
        i.name = (p["CFBundleDisplayName"] as? String) ?? (p["CFBundleName"] as? String)
        i.version = (p["CFBundleShortVersionString"] as? String) ?? (p["CFBundleVersion"] as? String)
        i.stack = Self.appStack(frameworks: ((try? fm.contentsOfDirectory(atPath: app.appendingPathComponent("Contents/Frameworks").path)) ?? []),
                                hasSeal: isFile("Contents/Resources/nps5-seal.txt", in: app))
        // built on: the bundle's marker, else the Info.plist
        let parent = app.deletingLastPathComponent()
        if parent.lastPathComponent == "apps", parent.deletingLastPathComponent().lastPathComponent == "scratch" {
            let root = parent.deletingLastPathComponent().deletingLastPathComponent()
            if isFile("play", in: root) { i.ownerBundle = root.standardizedFileURL.path }
            i.date = (try? fm.attributesOfItem(atPath: parent.appendingPathComponent(".\(id).built").path))?[.modificationDate] as? Date
        }
        if i.date == nil { i.date = (try? fm.attributesOfItem(atPath: plistURL.path))?[.modificationDate] as? Date }
        i.size = Self.treeSize(app, limit: 30000)
        return Hit(item: i)
    }

    /// The renderer stack from what the app carries. The v2.0 translator ships libnps5_gpu (AnyPS5) next to the Metal-capable psm / Keel renderer; the
    /// older line ships only the Vulkan loader and KosmicKrisp / MoltenVK. A heuristic, not a promise: the bundle's own version wins when it is known.
    public static func appStack(frameworks: [String], hasSeal: Bool) -> BuildStack {
        let f = frameworks.map { $0.lowercased() }
        if f.contains(where: { $0.contains("psm") || $0.contains("keel") || $0.hasPrefix("libnps5_gpu") }) { return .v2 }
        if f.contains(where: { $0.contains("vulkan") || $0.contains("moltenvk") || $0.contains("kosmickrisp") }) { return .older }
        return hasSeal ? .v2 : .unknown
    }

    static func treeSize(_ dir: URL, limit: Int) -> Int64 {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: []) else { return 0 }
        var total: Int64 = 0, n = 0
        for case let u as URL in e {
            n += 1; if n > limit { break }
            if let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true { total += Int64(v.fileSize ?? 0) }
        }
        return total
    }

    /// A dump folder: sce_sys/param.json (or app0/sce_sys/param.json) with a title id.
    func classifyDump(_ dir: URL, _ ctx: Ctx) -> Hit? {
        guard isFile("sce_sys/param.json", in: dir) || isFile("app0/sce_sys/param.json", in: dir) else { return nil }
        let path = dir.standardizedFileURL.path
        guard !dir.pathComponents.contains(where: { $0.uppercased().hasPrefix("DLC") }) else { return nil }
        guard let id = ScanIDs.dumpTitleID(dir) else { return nil }
        let m = mtime(dir)
        if let c = ctx.cached["source:" + path], c.mtime == m { var r = c; r.offline = nil; return Hit(item: r, reused: true) }
        var i = FoundItem(path: path, kind: .source)
        i.titleID = id; i.mtime = m; i.sourceForm = "dump"
        i.name = ScanIDs.dumpName(dir)
        i.date = Date(timeIntervalSince1970: m)
        return Hit(item: i)
    }

    /// A .pkg (PS5 FIH / PS4 CNT header, a title id in the name or the header) or an nps5-pack zip.
    func classifyFile(_ u: URL, _ ctx: Ctx) -> Hit? {
        let name = u.lastPathComponent
        let path = u.standardizedFileURL.path
        let at = try? fm.attributesOfItem(atPath: path)
        let m = (at?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (at?[.size] as? NSNumber)?.int64Value
        if Self.isPackName(name) {
            if let c = ctx.cached["pack:" + path], c.mtime == m { var r = c; r.offline = nil; return Hit(item: r, reused: true) }
            var i = FoundItem(path: path, kind: .pack)
            i.mtime = m; i.size = size; i.date = Date(timeIntervalSince1970: m)
            i.titleID = ScanIDs.firstID(in: name)
            if let j = Self.readPackJSON(u) {
                if let t = j["title"] as? String, ScanIDs.isTitleID(t) { i.titleID = t }
                i.packBundleID = j["bundle"] as? String
                i.name = (j["app"] as? String).map { ($0 as NSString).deletingPathExtension }
                if let made = j["made"] as? String, let d = Self.madeFormatter.date(from: made) { i.date = d }
                i.sourceForm = j["format"] as? String   // "nps5pack/1"
            }
            return i.titleID == nil ? nil : Hit(item: i)
        }
        guard name.hasSuffix(".pkg"), !name.uppercased().contains("DLC"), !u.pathComponents.contains(where: { $0.uppercased().hasPrefix("DLC") }),
              (size ?? 0) > 4096 else { return nil }
        if let c = ctx.cached["source:" + path], c.mtime == m { var r = c; r.offline = nil; return Hit(item: r, reused: true) }
        guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
        defer { try? h.close() }
        guard let data = try? h.read(upToCount: 64 * 1024), data.count >= 4 else { return nil }
        let magic = [UInt8](data.prefix(4))
        guard magic == PkgArt.fih || magic == PkgArt.cnt else { return nil }
        let ascii = String(decoding: data.map { (0x20...0x7e).contains($0) ? $0 : 0x20 }, as: UTF8.self)
        guard let id = ScanIDs.firstID(in: name) ?? ScanIDs.firstID(in: ascii) else { return nil }
        var i = FoundItem(path: path, kind: .source)
        i.titleID = id; i.mtime = m; i.size = size; i.sourceForm = "pkg"; i.date = Date(timeIntervalSince1970: m)
        return Hit(item: i)
    }

    static let madeFormatter: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()

    /// pack.json from the zip (`unzip -p`: only the central directory and that one small entry are read). Gives up after 10 s.
    static func readPackJSON(_ zip: URL) -> [String: Any]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", zip.path, "pack.json"]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: killer)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
}

/// A classified item and whether it came unchanged from the cache.
struct Hit { var item: FoundItem; var reused = false }

/// Title ids beyond PlayBundle's PPSA: PS4 packages carry CUSA ids.
public enum ScanIDs {
    static let pattern = try! NSRegularExpression(pattern: "(PPSA|CUSA)[0-9]{5}")
    public static func firstID(in s: String) -> String? {
        guard let m = pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }
    public static func isTitleID(_ s: String) -> Bool { s.count == 9 && firstID(in: s) == s }
    static func params(_ dir: URL) -> [String: Any]? {
        for sub in ["sce_sys/param.json", "app0/sce_sys/param.json"] {
            if let d = try? Data(contentsOf: dir.appendingPathComponent(sub)), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return o }
        }
        return nil
    }
    public static func dumpTitleID(_ dir: URL) -> String? {
        guard let o = params(dir) else { return nil }
        if let t = o["titleId"] as? String, isTitleID(t) { return t }
        if let c = o["contentId"] as? String { return firstID(in: c) }
        return nil
    }
    static func dumpName(_ dir: URL) -> String? {
        guard let o = params(dir) else { return nil }
        if let l = o["localizedParameters"] as? [String: Any] {
            let key = (l["defaultLanguage"] as? String) ?? "en-US"
            if let e = l[key] as? [String: Any], let n = e["titleName"] as? String, !n.isEmpty { return n }
        }
        return nil
    }
}

public enum Spotlight {
    /// mdfind with a time limit; no output on failure (Spotlight off, or a drive that is not indexed simply has no hits).
    public static func mdfind(_ query: String, timeout: TimeInterval = 12) -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = [query]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}
