// The launcher's settings: one small JSON file, ~/Library/Application Support/NPS5 Launcher/settings.json, described by docs/settings.schema.json.
// Schema 1 grows only by optional fields: a reader ignores fields it does not know and a field never changes its meaning (as nxnative's launcher.json).
// Per-game overrides are stored only when set (nxnative's "saved choices": only what differs from the default is kept).
import Foundation

public struct BundleRef: Codable, Equatable, Hashable, Identifiable {
    public var path: String     // may start with ~
    public var label: String?
    public var id: String { path }
    public init(path: String, label: String? = nil) { self.path = path; self.label = label }
    public var url: URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL }
    public var displayName: String { label?.isEmpty == false ? label! : (path as NSString).abbreviatingWithTildeInPath }
}

/// A folder the player added to "Search locations" (Settings); the automatic ones (mounted drives, ~/Downloads ...) are only switched off by path.
public struct SearchLocation: Codable, Equatable, Hashable, Identifiable {
    public var path: String
    public var enabled: Bool?      // absent = on
    public var label: String?
    public var id: String { path }
    public init(path: String, enabled: Bool? = nil, label: String? = nil) { self.path = path; self.enabled = enabled; self.label = label }
    public var isOn: Bool { enabled ?? true }
    public var root: ScanRoot { ScanRoot(path: path, origin: .user, enabled: isOn, label: label) }
}

public struct GameOverride: Codable, Equatable {
    public var game: String?    // --game PATH (a .pkg or a dump folder)
    public var dlc: String?     // "off" -> --no-dlc; an absolute folder -> --dlc FOLDER; nil -> play's default (the DLC folder beside the game)
    public var cover: String?   // an image the player chose for the box front
    public var launchMode: String?          // "window" | "fullscreen": the saved answer of the Play sheet (nil = not asked yet)
    public var launchDisplay: String?       // the display's UUID (CGDisplayCreateUUIDFromDisplayID); nil = the main screen
    public var launchDisplayName: String?   // its name, to say which one is missing
    public var launchPercent: Int?          // window size, 33...100 % of the display (default 80)
    public var launchAsk: Bool?             // true = "Ask every time"
    public init(game: String? = nil, dlc: String? = nil, cover: String? = nil, launchMode: String? = nil, launchDisplay: String? = nil,
                launchDisplayName: String? = nil, launchPercent: Int? = nil, launchAsk: Bool? = nil) {
        self.game = game; self.dlc = dlc; self.cover = cover
        self.launchMode = launchMode; self.launchDisplay = launchDisplay; self.launchDisplayName = launchDisplayName; self.launchPercent = launchPercent; self.launchAsk = launchAsk
    }
    public var isEmpty: Bool {
        (game ?? "").isEmpty && (dlc ?? "").isEmpty && (cover ?? "").isEmpty && launchMode == nil && launchDisplay == nil && launchPercent == nil && launchAsk == nil
    }
}

public struct LauncherSettings: Codable, Equatable {
    public static let currentSchema = 1
    public static let defaultBundlePath = "~/nativeps5-v2.0"
    /// The top-level keys this build reads and writes; docs/settings.schema.json must list the same (LauncherSettingsTests checks it).
    public static let knownKeys: Set<String> = ["schema", "bundles", "selectedBundle", "showMissing", "games", "searchLocations", "searchOff", "showHomebrew", "hiddenTitles", "hiddenPaths", "showHidden", "madeApps"]
    public static let knownGameKeys: Set<String> = ["game", "dlc", "cover", "launchMode", "launchDisplay", "launchDisplayName", "launchPercent", "launchAsk"]
    public static let knownBundleKeys: Set<String> = ["path", "label"]

    public var schema: Int = currentSchema
    public var bundles: [BundleRef] = [BundleRef(path: defaultBundlePath)]
    public var selectedBundle: String? = nil
    public var showMissing: Bool = true
    public var games: [String: GameOverride] = [:]   // key "<bundle path>|<title id>" or "<title id>" (every bundle)
    public var searchLocations: [SearchLocation] = []  // folders the player added to the build / source search
    public var searchOff: [String] = []                // automatic search roots (paths) the player switched off
    public var showHomebrew: Bool = false              // homebrew / test titles (PPSA99xxx, testbed dumps) in the library and scan
    public var hiddenTitles: [String] = []             // title ids the player hid ("Hide from library")
    public var hiddenPaths: [String] = []              // folders (path prefixes) the player hid: everything found under them is left out
    public var showHidden: Bool = false                // show the hidden ones anyway (Settings > "Show hidden games")
    public var madeApps: [MadeApp] = []                // the Mac apps "Make Mac app" made (path, the libs and profile they were made from)

    public init() {}

    enum CodingKeys: String, CodingKey { case schema, bundles, selectedBundle, showMissing, games, searchLocations, searchOff, showHomebrew, hiddenTitles, hiddenPaths, showHidden, madeApps }
    public init(from d: Decoder) throws {   // every field optional: an older or hand-written file still loads
        let c = try d.container(keyedBy: CodingKeys.self)
        schema = (try? c.decodeIfPresent(Int.self, forKey: .schema)) ?? Self.currentSchema
        bundles = (try? c.decodeIfPresent([BundleRef].self, forKey: .bundles)) ?? [BundleRef(path: Self.defaultBundlePath)]
        if bundles.isEmpty { bundles = [BundleRef(path: Self.defaultBundlePath)] }
        selectedBundle = try? c.decodeIfPresent(String.self, forKey: .selectedBundle)
        showMissing = (try? c.decodeIfPresent(Bool.self, forKey: .showMissing)) ?? true
        games = (try? c.decodeIfPresent([String: GameOverride].self, forKey: .games)) ?? [:]
        searchLocations = (try? c.decodeIfPresent([SearchLocation].self, forKey: .searchLocations)) ?? []
        searchOff = (try? c.decodeIfPresent([String].self, forKey: .searchOff)) ?? []
        showHomebrew = (try? c.decodeIfPresent(Bool.self, forKey: .showHomebrew)) ?? false
        hiddenTitles = (try? c.decodeIfPresent([String].self, forKey: .hiddenTitles)) ?? []
        hiddenPaths = (try? c.decodeIfPresent([String].self, forKey: .hiddenPaths)) ?? []
        showHidden = (try? c.decodeIfPresent(Bool.self, forKey: .showHidden)) ?? false
        madeApps = (try? c.decodeIfPresent([MadeApp].self, forKey: .madeApps)) ?? []
    }

    public var currentBundle: BundleRef {
        bundles.first { $0.path == selectedBundle } ?? bundles[0]
    }

    /// Remember a made app (one per bundle + title: a new one replaces the old).
    public mutating func remember(_ app: MadeApp) { madeApps.removeAll { $0.id == app.id }; madeApps.append(app) }
    public mutating func forget(app id: String) { madeApps.removeAll { $0.id == id } }
    public func madeApp(bundle: BundleRef, title: String) -> MadeApp? { madeApps.first { $0.id == "\(bundle.path)|\(title)" } }

    public func override(bundle: BundleRef, title: String) -> GameOverride {
        games["\(bundle.path)|\(title)"] ?? games[title] ?? GameOverride()
    }
    public mutating func setOverride(_ o: GameOverride, bundle: BundleRef, title: String) {
        let k = "\(bundle.path)|\(title)"
        if o.isEmpty { games.removeValue(forKey: k) } else { games[k] = o }
    }

    public static func load(from url: URL) -> LauncherSettings {
        guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(LauncherSettings.self, from: data) else { return LauncherSettings() }
        return s
    }
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}

public enum LauncherPaths {
    public static let appName = "NPS5 Launcher"
    public static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(appName)
    }
    public static var settingsFile: URL { support.appendingPathComponent("settings.json") }
    /// NPS5_LAUNCHER_CACHE moves it (headless previews keep Application Support untouched).
    public static var artCache: URL {
        if let c = ProcessInfo.processInfo.environment["NPS5_LAUNCHER_CACHE"], !c.isEmpty { return URL(fileURLWithPath: c) }
        return support.appendingPathComponent("art")
    }
    /// The scan results (JSON). NPS5_LAUNCHER_SCAN_CACHE moves it.
    public static var scanCache: URL {
        if let c = ProcessInfo.processInfo.environment["NPS5_LAUNCHER_SCAN_CACHE"], !c.isEmpty { return URL(fileURLWithPath: c) }
        return support.appendingPathComponent("scan-cache.json")
    }
    public static var logs: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs").appendingPathComponent(appName)
    }
}
