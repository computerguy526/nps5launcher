// Cover art from the player's own game files, read at run time and cached; never bundled. A PS5 game folder carries sce_sys/icon0.png
// (square: the box front) and sce_sys/pic0.png / pic1.png (landscape key art: the backdrop). The cache keeps a copy keyed by the source's size and
// modification time so the library draws without touching a game drive.
import Foundation

public struct ArtSet: Equatable {
    public var front: URL?      // icon0
    public var backdrop: URL?   // pic1 / pic0
    public init(front: URL? = nil, backdrop: URL? = nil) { self.front = front; self.backdrop = backdrop }
}

public enum ArtLocator {
    static let fronts = ["icon0.png", "icon0.jpg"]
    static let backdrops = ["pic1.png", "pic0.png", "pic1.jpg", "pic0.jpg"]

    /// The art in the first folder that has some (each dir is an app0 / dump root; the images are in its sce_sys/).
    public static func find(in dirs: [URL]) -> ArtSet {
        var a = ArtSet()
        let fm = FileManager.default
        for d in dirs {
            let s = d.appendingPathComponent("sce_sys")
            if a.front == nil { a.front = fronts.map { s.appendingPathComponent($0) }.first { fm.fileExists(atPath: $0.path) } }
            if a.backdrop == nil { a.backdrop = backdrops.map { s.appendingPathComponent($0) }.first { fm.fileExists(atPath: $0.path) } }
        }
        return a
    }

    /// Every source in order: the player's chosen cover, sce_sys of a dump / unpacked app0, the package's own plain entries, and for the
    /// backdrop a frame of the newest run. Returns the cached files and a short word per source (for --list and the detail panel).
    public static func resolve(bundle: PlayBundle, title: Title, cover: URL? = nil, cache: URL = LauncherPaths.artCache, frames: Bool = true) -> (art: ArtSet, sources: [String]) {
        let dir = cache.appendingPathComponent(title.id)
        var src: [String] = []
        let found = find(in: title.appDirs)
        if found.front != nil { src.append("icon0 (game folder)") }
        if found.backdrop != nil { src.append("key art (game folder)") }
        var art = cached(found, title: title.id, cover: cover, cache: cache)
        if cover != nil { src.insert("cover (chosen)", at: 0) }
        if let pkg = title.gameLocation, pkg.pathExtension.lowercased() == "pkg" || (try? PkgArt.entries(pkg)) != nil, art.front == nil || art.backdrop == nil {
            let p = PkgArt.extractArt(pkg, to: dir.appendingPathComponent("pkg"))
            if art.front == nil, let f = p.front { art.front = f; src.append("icon0 (package)") }
            if art.backdrop == nil, let b = p.backdrop { art.backdrop = b; src.append("key art (package)") }
        }
        if frames, art.backdrop == nil, let f = FrameArt.backdrop(bundle: bundle, title: title.id, dir: dir) {
            art.backdrop = f; src.append("frame (last run)")
        }
        return (art, src)
    }

    /// What the cache already holds for a title (no source is touched): the first paint of the library.
    public static func cachedOnly(_ id: String, cache: URL = LauncherPaths.artCache) -> ArtSet {
        let dir = cache.appendingPathComponent(id)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        func pick(_ p: String) -> URL? { names.first { $0.hasPrefix(p + ".") && !$0.hasSuffix(".stamp") }.map { dir.appendingPathComponent($0) } }
        return ArtSet(front: pick("front"), backdrop: pick("backdrop"))
    }

    /// Fills what `art` lacks from everything the scan found for the title: a dump's sce_sys, a built app's, the .pkg's own entries, and (backdrop) a
    /// frame of the last run of the bundle that runs it. Cached like all art.
    public static func fill(_ art: ArtSet, items: [FoundItem], title id: String, runBundle: PlayBundle? = nil, cache: URL = LauncherPaths.artCache) -> ArtSet {
        var art = art
        if art.front != nil && art.backdrop != nil { return art }
        let online = items.filter { $0.offline != true }
        var dirs: [URL] = []
        for i in online {
            switch i.kind {
            case .source where i.sourceForm == "dump": dirs.append(i.url)
            case .app: dirs += ["", "Contents", "Contents/Resources", "Contents/Resources/app0"].map { $0.isEmpty ? i.url : i.url.appendingPathComponent($0) }
            default: break
            }
        }
        let c = cached(find(in: dirs), title: id, cache: cache)
        if art.front == nil { art.front = c.front }
        if art.backdrop == nil { art.backdrop = c.backdrop }
        if art.front == nil || art.backdrop == nil {
            for i in online where i.kind == .source && i.sourceForm != "dump" {
                let p = PkgArt.extractArt(i.url, to: cache.appendingPathComponent(id).appendingPathComponent("pkg"))
                if art.front == nil, let f = p.front { art.front = copy(f, to: cache.appendingPathComponent(id), name: "front") ?? f }
                if art.backdrop == nil, let b = p.backdrop { art.backdrop = copy(b, to: cache.appendingPathComponent(id), name: "backdrop") ?? b }
                if art.front != nil && art.backdrop != nil { break }
            }
        }
        if art.backdrop == nil, let rb = runBundle, let f = FrameArt.backdrop(bundle: rb, title: id, dir: cache.appendingPathComponent(id)) { art.backdrop = f }
        return art
    }

    /// Copies the found art into cache/<ID>/ (front.<ext>, backdrop.<ext>) when the source changed, returns the cached set.
    /// A previously cached set is returned when the source is gone (a drive unplugged).
    public static func cached(_ found: ArtSet, title: String, cover: URL? = nil, cache: URL = LauncherPaths.artCache) -> ArtSet {
        let dir = cache.appendingPathComponent(title)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return ArtSet(front: copy(cover ?? found.front, to: dir, name: "front"), backdrop: copy(found.backdrop, to: dir, name: "backdrop"))
    }

    static func copy(_ src: URL?, to dir: URL, name: String) -> URL? {
        let fm = FileManager.default
        let existing = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).first { $0.hasPrefix(name + ".") && !$0.hasSuffix(".stamp") }
            .map { dir.appendingPathComponent($0) }
        guard let src, let at = try? fm.attributesOfItem(atPath: src.path) else { return existing }
        let stamp = "\(src.path)\t\((at[.size] as? NSNumber)?.int64Value ?? 0)\t\((at[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        let stampURL = dir.appendingPathComponent(name + ".stamp")
        let dst = dir.appendingPathComponent(name + "." + (src.pathExtension.isEmpty ? "png" : src.pathExtension.lowercased()))
        if let e = existing, e == dst, (try? String(contentsOf: stampURL, encoding: .utf8)) == stamp { return dst }
        if let e = existing { try? fm.removeItem(at: e) }
        do {
            try fm.copyItem(at: src, to: dst)
            try stamp.write(to: stampURL, atomically: true, encoding: .utf8)
            return dst
        } catch { return nil }
    }
}

/// The shader cache's state as the bundle's own tool sees it (read only): `nps5 cache status <ID> --renderer metal` from the bundle, the same
/// call play makes before it decides to prepare. Exit 0 / "state: prepared" = prepared.
public enum ShaderProbe {
    public static func arguments(bundle: PlayBundle, title: String) -> [String] {
        let script = #"cd "$1" && export NPS5_ROOT="$1" PATH="$1/bin:$1/ps5recomp/bin:/usr/bin:/bin:/usr/sbin:/sbin" && . nativeps5/scripts/nps5-env.sh && cd nativeps5 && exec scripts/nps5 cache status "$2" --renderer metal"#
        return ["-c", script, "nps5-launcher-probe", bundle.root.path, title]
    }
    public static func parse(output: String, exitCode: Int32) -> ShaderCache {
        if let line = output.split(separator: "\n").last(where: { $0.hasPrefix("state: ") }) {
            return line.hasSuffix("prepared") && !line.contains("not") ? .prepared : .notPrepared
        }
        return exitCode == 0 ? .prepared : .unknown   // no state line: the tool failed for its own reasons, we cannot tell
    }
}
