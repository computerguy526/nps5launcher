// Per-player "Hide from library": title ids (hiddenTitles) and folder prefixes (hiddenPaths) the player does not want to see. Hidden items
// leave the library, the scan results and "Found elsewhere" unless Settings > "Show hidden games" is on (or `--show-hidden` for --scan).
// Nothing is deleted or changed on disk; the rules live only in the player's own settings.json.
import Foundation

public struct HiddenRules: Equatable {
    public var titles: Set<String>
    public var paths: [String]      // absolute, standardized, no trailing slash

    public init(titles: [String] = [], paths: [String] = []) {
        self.titles = Set(titles.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        self.paths = paths.compactMap(Self.normalize)
    }
    public init(_ s: LauncherSettings) { self.init(titles: s.hiddenTitles, paths: s.hiddenPaths) }

    public var isEmpty: Bool { titles.isEmpty && paths.isEmpty }

    static func normalize(_ p: String) -> String? {
        let t = p.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        var s = URL(fileURLWithPath: (t as NSString).expandingTildeInPath).standardizedFileURL.path
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// True when `path` is one of the hidden folders or inside one (a prefix on a folder boundary: /a/b hides /a/b/c, not /a/bc).
    public func hidesPath(_ path: String?) -> Bool {
        guard let path, !path.isEmpty, !paths.isEmpty else { return false }
        let p = URL(fileURLWithPath: path).standardizedFileURL.path
        return paths.contains { $0 == "/" || p == $0 || p.hasPrefix($0 + "/") }
    }
    public func hides(id: String?, path: String? = nil) -> Bool {
        if let id, titles.contains(id) { return true }
        return hidesPath(path)
    }
    public func hides(_ i: FoundItem) -> Bool { hides(id: i.titleID, path: i.path) || hidesPath(i.ownerBundle) }
    public func hides(_ t: Title) -> Bool { hides(id: t.id, path: t.gameLocation?.path) || hidesPath(t.appURL?.path) }

    public func filter(_ r: ScanResult) -> ScanResult {
        guard !isEmpty else { return r }
        var o = r
        o.items = r.items.filter { !hides($0) }
        return o
    }
    public func filter(_ ts: [Title]) -> [Title] { isEmpty ? ts : ts.filter { !hides($0) } }
}

public extension LauncherSettings {
    var hiddenRules: HiddenRules { HiddenRules(self) }
    func isHidden(title id: String) -> Bool { hiddenTitles.contains(id) }
    mutating func hide(title id: String) { if !hiddenTitles.contains(id) { hiddenTitles.append(id) } }
    mutating func unhide(title id: String) { hiddenTitles.removeAll { $0 == id } }
    mutating func hide(path: String) { if !hiddenPaths.contains(path) { hiddenPaths.append(path) } }
    mutating func unhide(path: String) { hiddenPaths.removeAll { $0 == path } }
}
