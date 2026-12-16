// Where and how the game window opens: the player's choice (display, full screen or window + size), saved per game, and its mapping to the
// words the runtime reads on the player path (all through `./play GAME -- --env K=V`; nps5 run scrubs the environment and passes only --env words).
//   NPS5_WINDOW_SCREEN=<builtin|main|INDEX>[:center]  window.cpp PlaceWindow / Keel::Host::ParseScreenSpec (INDEX = SDL_GetDisplays order)
//   NPS5_WINDOW_PERCENT=1..100                        size of the usable display (runtime default 33, a test size)
//   KYTY_GPU_FULLSCREEN=1                             start fullscreen (kytyGpuBridge.cpp); with NPS5_WINDOW_SCREEN set the window is placed on that
//                                                     display first and enters fullscreen there (PlaceBeforeFullscreen)
import Foundation
import AppKit
import CoreGraphics

public struct DisplayInfo: Equatable, Identifiable {
    public var id: UInt32            // CGDirectDisplayID (changes between sessions)
    public var uuid: String          // CGDisplayCreateUUIDFromDisplayID: stable, what is saved
    public var name: String
    public var isBuiltin: Bool
    public var isMain: Bool          // the menu-bar display = SDL_GetPrimaryDisplay = the runtime's "main"
    public var width: Int
    public var height: Int
    public var index: Int            // position in CGGetActiveDisplayList (SDL's display order on macOS)
    public init(id: UInt32, uuid: String, name: String, isBuiltin: Bool, isMain: Bool, width: Int, height: Int, index: Int) {
        self.id = id; self.uuid = uuid; self.name = name; self.isBuiltin = isBuiltin; self.isMain = isMain; self.width = width; self.height = height; self.index = index
    }
}

public enum Displays {
    /// The connected displays, main one first as the OS lists them.
    public static func current() -> [DisplayInfo] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return [] }
        let main = CGMainDisplayID()
        var names: [UInt32: String] = [:]
        for s in NSScreen.screens {
            if let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber { names[num.uint32Value] = s.localizedName }
        }
        return (0..<Int(n)).map { i in
            let d = ids[i]
            let uuid = CGDisplayCreateUUIDFromDisplayID(d).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "display-\(d)"
            let b = CGDisplayBounds(d)
            return DisplayInfo(id: d, uuid: uuid, name: names[d] ?? "Display \(i + 1)", isBuiltin: CGDisplayIsBuiltin(d) != 0, isMain: d == main,
                               width: Int(b.width), height: Int(b.height), index: i)
        }
    }
}

public enum LaunchMode: String, Codable, Equatable { case window, fullscreen }

public struct LaunchChoice: Equatable {
    public static let defaultPercent = 80
    public static let minPercent = 33
    public var mode: LaunchMode
    public var displayUUID: String?    // nil = the main screen
    public var percent: Int
    public init(mode: LaunchMode = .window, displayUUID: String? = nil, percent: Int = LaunchChoice.defaultPercent) {
        self.mode = mode; self.displayUUID = displayUUID; self.percent = min(100, max(Self.minPercent, percent))
    }
    /// No saved choice and the question skipped: a window at 80 % on the main screen, centred.
    public static let `default` = LaunchChoice()
}

public enum LaunchAsk: Equatable {
    case first                    // nothing saved yet
    case requested                // "Ask every time", or Option-click / long-press on Play
    case missingDisplay(String)   // the saved display is not connected (its name)
}

public enum LaunchResolution: Equatable {
    case launch(LaunchChoice)
    case ask(LaunchAsk)
}

public enum LaunchPolicy {
    /// The saved choice of a game (nil when none was saved).
    public static func saved(_ o: GameOverride) -> LaunchChoice? {
        guard let m = o.launchMode.flatMap(LaunchMode.init(rawValue:)) else { return nil }
        return LaunchChoice(mode: m, displayUUID: (o.launchDisplay ?? "").isEmpty ? nil : o.launchDisplay, percent: o.launchPercent ?? LaunchChoice.defaultPercent)
    }

    /// Ask, or launch with the saved choice. A saved display that is gone asks again; with a single screen there is no display to ask about.
    public static func resolve(_ o: GameOverride, displays: [DisplayInfo], forceAsk: Bool = false) -> LaunchResolution {
        if forceAsk || o.launchAsk == true { return .ask(.requested) }
        guard var c = saved(o) else { return .ask(.first) }
        if let u = c.displayUUID, !displays.contains(where: { $0.uuid == u }) {
            if displays.count > 1 { return .ask(.missingDisplay(o.launchDisplayName ?? "the saved display")) }
            c.displayUUID = nil
        }
        return .launch(c)
    }

    /// What start() uses when no sheet answered (headless --run, the default of a skipped question): saved choice, else 80 % window on main.
    /// A saved display that is not connected falls back to the main screen.
    public static func effective(_ o: GameOverride, displays: [DisplayInfo]) -> LaunchChoice {
        var c = saved(o) ?? .default
        if let u = c.displayUUID, !displays.contains(where: { $0.uuid == u }) { c.displayUUID = nil }
        return c
    }

    /// NPS5_WINDOW_SCREEN word for a display: the built-in panel and the main screen by name, any other by index.
    public static func screenWord(_ uuid: String?, displays: [DisplayInfo]) -> String {
        guard let uuid, let d = displays.first(where: { $0.uuid == uuid }) else { return "main" }
        if d.isBuiltin { return "builtin" }
        if d.isMain { return "main" }
        return String(d.index)
    }

    /// `--env` words (without the --env itself).
    public static func envWords(_ c: LaunchChoice, displays: [DisplayInfo]) -> [String] {
        let screen = screenWord(c.displayUUID, displays: displays)
        switch c.mode {
        case .window: return ["NPS5_WINDOW_SCREEN=\(screen):center", "NPS5_WINDOW_PERCENT=\(c.percent)"]
        case .fullscreen: return ["NPS5_WINDOW_SCREEN=\(screen)", "KYTY_GPU_FULLSCREEN=1"]
        }
    }

    /// The tail of play's argv: `-- --env K=V ...` (play passes it to `nps5 run`).
    public static func playArguments(_ c: LaunchChoice, displays: [DisplayInfo]) -> [String] {
        ["--"] + envWords(c, displays: displays).flatMap { ["--env", $0] }
    }

    /// Writes the answer into the game's override. remember = false leaves it untouched.
    public static func remember(_ c: LaunchChoice, displays: [DisplayInfo], in o: inout GameOverride) {
        o.launchMode = c.mode.rawValue
        o.launchPercent = c.percent
        let d = displays.first { $0.uuid == c.displayUUID }
        o.launchDisplay = displays.count > 1 ? c.displayUUID : o.launchDisplay
        o.launchDisplayName = displays.count > 1 ? d?.name : o.launchDisplayName
    }
}

/// The state of the sheet (kept apart from the view so the controller and the tests drive the same code).
public struct LaunchDraft: Equatable {
    public var displays: [DisplayInfo]
    public var selected: Int
    public var mode: LaunchMode
    public var percent: Int
    public var remember = true
    public init(displays: [DisplayInfo], start: LaunchChoice?) {
        self.displays = displays
        let c = start ?? .default
        mode = c.mode; percent = c.percent
        selected = displays.firstIndex { $0.uuid == c.displayUUID } ?? displays.firstIndex { $0.isMain } ?? 0
    }
    public var multiple: Bool { displays.count > 1 }
    public var choice: LaunchChoice {
        // the main screen is stored as "no display" so a single-screen choice survives a second screen
        LaunchChoice(mode: mode, displayUUID: multiple && displays.indices.contains(selected) ? displays[selected].uuid : nil, percent: percent)
    }
    public mutating func cycleDisplay(_ step: Int) {
        guard multiple else { return }
        selected = (selected + step + displays.count) % displays.count
    }
    public mutating func toggleMode() { mode = mode == .window ? .fullscreen : .window }
    public mutating func bumpPercent(_ d: Int) { percent = min(100, max(LaunchChoice.minPercent, percent + d)) }
}
