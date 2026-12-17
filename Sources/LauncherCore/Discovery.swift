// Title discovery and state detection for one bundle, from the files `play` leaves (play and README-M5.md are the contract):
//   profiles      nativeps5/games/<ID>/game.tsv, row "name" (what ./play --list prints)
//   the game      games/*<ID>*.pkg, games/<ID>/, games/*<ID>*/ (not games/DLC*), a dump / .pkg whose own data names the ID, games/dump-location.txt
//   built         scratch/apps/.<ID>.built + an app whose CFBundleIdentifier is com.nativeps5.<ID> with an executable Contents/MacOS/nps5-title
//   save          scratch/userdata/<ID>/user (this Mac's), saves/<ID>/save (a +saves bundle's)
//   last played   newest scratch/runs/<ID>/release_play_* folder
//   busy          scratch/.play.lock/owner = "<pid> <start time>" of a live process
// Nothing here runs `play` or changes the bundle.
import Foundation

public enum TitleState: String, Equatable {
    case notInstalled, foundElsewhere, needsFirstStart, needsShaders, ready
    public var label: String {
        switch self {
        case .notInstalled: return "Not installed"
        case .foundElsewhere: return "Found elsewhere"
        case .needsFirstStart: return "Needs first start"
        case .needsShaders: return "Needs shaders"
        case .ready: return "Ready"
        }
    }
}

public enum ShaderCache: Equatable { case unknown, prepared, notPrepared }

public struct Title: Identifiable, Equatable {
    public let id: String          // PPSA21567
    public var name: String        // from the profile (game.tsv "name")
    public var gameLocation: URL?  // the .pkg or dump folder play would use (nil = not found)
    public var gameFromOverride = false
    public var onDrive = false     // found through dump-location.txt
    public var appURL: URL?        // scratch/apps/<name>.app with com.nativeps5.<ID>
    public var built = false
    public var shaders: ShaderCache = .unknown
    public var hasSave = false
    public var bundleSave = false
    public var lastPlayed: Date?
    public var appDirs: [URL] = [] // app0 folders that may hold sce_sys art
    public var found = 0           // builds / packs / sources found outside this bundle (BuildScan)
    public var foundVolume: String? // the drive the first of them is on (nil: this Mac's disk)
    public var foundOffline = false // ... and that drive is not mounted now
    public var runBundle: String?  // a working build elsewhere: its own bundle (folder with ./play) runs it
    public var hasProfile = true   // false: the title is known only from what the scan found; this bundle has no profile for it
    public init(id: String, name: String) { self.id = id; self.name = name }
    public var state: TitleState {
        if built { return shaders == .notPrepared ? .needsShaders : .ready }
        if runBundle != nil { return .ready }
        if gameLocation == nil { return found > 0 ? .foundElsewhere : .notInstalled }
        return .needsFirstStart
    }
    /// What the chip says: "Found on ExampleDrive" instead of the generic state.
    public var chipLabel: String {
        guard state == .foundElsewhere else { return state.label }
        return "Found on " + (foundVolume ?? "this Mac") + (foundOffline ? " (offline)" : "")
    }
    /// A game this bundle can start: a profile here, and a game (or a built app) here.
    public var playable: Bool { hasProfile && state != .notInstalled && state != .foundElsewhere }
}

public struct PlayBundle {
    public let root: URL
    public init(root: URL) { self.root = root.standardizedFileURL }
    public var playURL: URL { root.appendingPathComponent("play") }
    public var exists: Bool { FileManager.default.isExecutableFile(atPath: playURL.path) && FileManager.default.fileExists(atPath: profilesDir.path) }
    var profilesDir: URL { root.appendingPathComponent("nativeps5/games") }
    var gamesDir: URL { root.appendingPathComponent("games") }
    public var scratch: URL { root.appendingPathComponent("scratch") }
    var fm: FileManager { .default }

    static let idPattern = try! NSRegularExpression(pattern: "PPSA[0-9]{5}")
    public static func isTitleID(_ s: String) -> Bool { s.count == 9 && firstID(in: s) == s }
    static func firstID(in s: String) -> String? {
        let r = NSRange(s.startIndex..., in: s)
        guard let m = idPattern.firstMatch(in: s, range: r), let rr = Range(m.range, in: s) else { return nil }
        return String(s[rr])
    }

    /// The profiles with a name, sorted by ID: the same set as ./play --list.
    public func profiles() -> [(id: String, name: String)] {
        guard let ids = try? fm.contentsOfDirectory(atPath: profilesDir.path) else { return [] }
        return ids.filter(Self.isTitleID).sorted().compactMap { id in
            guard let n = Self.profileName(profilesDir.appendingPathComponent(id).appendingPathComponent("game.tsv")) else { return nil }
            return (id, n)
        }
    }

    static func profileName(_ tsv: URL) -> String? {
        guard let text = try? String(contentsOf: tsv, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let cols = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            if cols.count == 2, cols[0] == "name" {
                let n = cols[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return n.isEmpty ? nil : n
            }
        }
        return nil
    }

    // MARK: the game

    /// The .pkg or dump folder for the title, in play's order. `volumes` is where dump-location.txt paths are looked for (tests pass a fixture).
    public func findGame(_ id: String, volumes: URL = URL(fileURLWithPath: "/Volumes")) -> (url: URL, onDrive: Bool)? {
        let entries = ((try? fm.contentsOfDirectory(atPath: gamesDir.path)) ?? []).sorted()
        func isDir(_ u: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
        // 1: by name (games/*ID*.pkg, games/ID/, games/*ID*/)
        for e in entries where e.contains(id) && e.hasSuffix(".pkg") && !e.hasPrefix("DLC") { return (gamesDir.appendingPathComponent(e), false) }
        if isDir(gamesDir.appendingPathComponent(id)) { return (gamesDir.appendingPathComponent(id), false) }
        for e in entries where e.contains(id) && !e.hasPrefix("DLC") && isDir(gamesDir.appendingPathComponent(e)) { return (gamesDir.appendingPathComponent(e), false) }
        // 2: no name has an ID: a package or dump folder whose own data says it is this title (play asks `nps5 gamesrc`; we read the same fields cheaply)
        for e in entries where !e.hasPrefix("DLC") && Self.firstID(in: e) == nil {
            let u = gamesDir.appendingPathComponent(e)
            if e.hasSuffix(".pkg") { if (PkgArt.titleID(u) ?? Self.pkgTitleID(u)) == id { return (u, false) } }
            else if isDir(u), Self.dumpTitleID(u) == id { return (u, false) }
        }
        // 3: games/dump-location.txt: "<path>" or "<ID> <path>", relative to any mounted volume's root
        if let text = try? String(contentsOf: gamesDir.appendingPathComponent("dump-location.txt"), encoding: .utf8) {
            let vols = ((try? fm.contentsOfDirectory(atPath: volumes.path)) ?? []).sorted()
            for raw in text.components(separatedBy: .newlines) {
                var rel = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                if rel.isEmpty { continue }
                if let sp = rel.firstIndex(of: " "), Self.isTitleID(String(rel[..<sp])) {
                    if String(rel[..<sp]) != id { continue }
                    rel = String(rel[rel.index(after: sp)...])
                }
                for v in vols {
                    let u = volumes.appendingPathComponent(v).appendingPathComponent(rel)
                    guard fm.fileExists(atPath: u.path) else { continue }
                    // a bare line may name another title's dump: accept it only when nothing says otherwise
                    let other = (u.pathExtension == "pkg" ? (PkgArt.titleID(u) ?? Self.pkgTitleID(u)) : Self.dumpTitleID(u)) ?? Self.firstID(in: rel)
                    if other == nil || other == id { return (u, true) }
                }
            }
        }
        return nil
    }

    /// The title ID in a package's header: the content ID (EP9000-PPSA21567_00-...) sits in the first kilobytes of PS4/PS5 packages.
    public static func pkgTitleID(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let data = try? h.read(upToCount: 64 * 1024) else { return nil }
        return firstID(in: String(decoding: data.map { (0x20...0x7e).contains($0) ? $0 : 0x20 }, as: UTF8.self))
    }

    /// A dump folder's sce_sys/param.json titleId (or app0/sce_sys/...).
    public static func dumpTitleID(_ dir: URL) -> String? {
        for sub in ["sce_sys/param.json", "app0/sce_sys/param.json"] {
            let u = dir.appendingPathComponent(sub)
            if let d = try? Data(contentsOf: u), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if let t = o["titleId"] as? String, isTitleID(t) { return t }
                if let c = o["contentId"] as? String, let t = firstID(in: c) { return t }
            }
        }
        return nil
    }

    // MARK: built app, save, runs

    public func findApp(_ id: String) -> URL? {
        let apps = scratch.appendingPathComponent("apps")
        for e in ((try? fm.contentsOfDirectory(atPath: apps.path)) ?? []).sorted() where e.hasSuffix(".app") {
            let a = apps.appendingPathComponent(e)
            if let d = try? Data(contentsOf: a.appendingPathComponent("Contents/Info.plist")),
               let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
               p["CFBundleIdentifier"] as? String == "com.nativeps5.\(id)" { return a }
        }
        return nil
    }

    public func isBuilt(_ id: String, app: URL?) -> Bool {
        guard let app else { return false }
        return fm.fileExists(atPath: scratch.appendingPathComponent("apps/.\(id).built").path)
            && fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/nps5-title").path)
    }

    public func lastPlayed(_ id: String) -> Date? {
        let runs = scratch.appendingPathComponent("runs/\(id)")
        let names = (try? fm.contentsOfDirectory(atPath: runs.path)) ?? []
        return names.filter { $0.hasPrefix("release_play_") }.compactMap {
            (try? fm.attributesOfItem(atPath: runs.appendingPathComponent($0).path))?[.modificationDate] as? Date
        }.max()
    }

    public func hasSave(_ id: String) -> Bool {
        let u = scratch.appendingPathComponent("userdata/\(id)/user")
        return !((try? fm.contentsOfDirectory(atPath: u.path)) ?? []).filter { $0 != ".DS_Store" }.isEmpty
    }
    public func hasBundleSave(_ id: String) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: root.appendingPathComponent("saves/\(id)/save").path, isDirectory: &d) && d.boolValue
    }

    /// app0 folders that may carry the game's own sce_sys art: the dump itself, and the folders play unpacked into scratch/game/.
    public func artDirs(_ id: String, game: URL?) -> [URL] {
        var out: [URL] = []
        if let g = game, g.pathExtension != "pkg" { out += [g, g.appendingPathComponent("app0")] }
        let gd = scratch.appendingPathComponent("game")
        for e in ((try? fm.contentsOfDirectory(atPath: gd.path)) ?? []).sorted() {
            let a0 = gd.appendingPathComponent(e).appendingPathComponent("app0")
            if e.contains(id) || Self.dumpTitleID(a0) == id { out.append(a0) }
        }
        return out
    }

    /// Another ./play holds the bundle's lock (its owner line names a live pid). Same test as play's owner_alive, minus the start time.
    public func busyPID() -> Int32? {
        guard let o = try? String(contentsOf: scratch.appendingPathComponent(".play.lock/owner"), encoding: .utf8),
              let p = Int32(o.split(separator: " ").first ?? "") , p > 0 else { return nil }
        return kill(p, 0) == 0 || errno == EPERM ? p : nil
    }

    public func title(_ id: String, name: String, override: GameOverride = GameOverride(), volumes: URL = URL(fileURLWithPath: "/Volumes")) -> Title {
        var t = Title(id: id, name: name)
        if let g = override.game, !g.isEmpty, fm.fileExists(atPath: (g as NSString).expandingTildeInPath) {
            t.gameLocation = URL(fileURLWithPath: (g as NSString).expandingTildeInPath); t.gameFromOverride = true
        } else if let f = findGame(id, volumes: volumes) {
            t.gameLocation = f.url; t.onDrive = f.onDrive
        }
        t.appURL = findApp(id)
        t.built = isBuilt(id, app: t.appURL)
        t.hasSave = hasSave(id)
        t.bundleSave = hasBundleSave(id)
        t.lastPlayed = lastPlayed(id)
        t.appDirs = artDirs(id, game: t.gameLocation)
        return t
    }

    public func titles(settings: LauncherSettings = LauncherSettings(), bundleRef: BundleRef? = nil, volumes: URL = URL(fileURLWithPath: "/Volumes")) -> [Title] {
        let ref = bundleRef ?? BundleRef(path: root.path)
        return profiles().map { title($0.id, name: $0.name, override: settings.override(bundle: ref, title: $0.id), volumes: volumes) }
    }
}

/// `./play --help` lists the options this bundle's play knows; a newer play may add some (--pack, --unpack).
public struct PlayCapabilities: Equatable {
    public var pack = false
    public var unpack = false
    public var exportSave = true
    public var dlc = true
    public init(helpText: String) {
        pack = helpText.contains("--pack")
        unpack = helpText.contains("--unpack")
        exportSave = helpText.contains("--export-save")
        dlc = helpText.contains("--no-dlc")
    }
    public init() {}
}
