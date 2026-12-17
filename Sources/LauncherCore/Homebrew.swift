// Homebrew / test titles (the developer's own test programs: a testbed dump, a UI lab, a GPU demo) are not games: the library and the scan
// results leave them out unless Settings > "Show homebrew / test titles" is on. Rules: a PPSA99xxx id (not a real publisher range), an id on the
// known list, or anything found under a testbed/ folder.
import Foundation

public enum HomebrewFilter {
    public static let knownIDs: Set<String> = ["PPSA47402", "PPSA99050", "PPSA99997", "PPSA99300"]   // Syobon Action, Homebrew UI Lab, AGC Gears, RPCS3

    public static func isHomebrew(id: String?, path: String? = nil) -> Bool {
        if let id, id.hasPrefix("PPSA99") || knownIDs.contains(id) { return true }
        if let path, path.split(separator: "/").contains("testbed") { return true }
        return false
    }
    public static func isHomebrew(_ i: FoundItem) -> Bool { isHomebrew(id: i.titleID, path: i.path) || isHomebrew(id: nil, path: i.ownerBundle ?? "") }

    /// The scan without the homebrew items (profiles inside a bundle keep their own entries; a bundle under testbed/ goes too).
    public static func filter(_ r: ScanResult) -> ScanResult {
        var o = r
        o.items = r.items.filter { !isHomebrew($0) }
        return o
    }
}
