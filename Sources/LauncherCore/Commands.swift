// What the launcher asks `play` to do, as argv (play is a black box: options in, exit code and log text out).
import Foundation

public enum PlayAction: Equatable {
    case play, buildOnly, prepareOnly, pack, exportSave, unpack(URL)
    public var label: String {
        switch self {
        case .play: return "Play"
        case .buildOnly: return "Build only"
        case .prepareOnly: return "Prepare shaders"
        case .pack: return "Pack"
        case .exportSave: return "Export save"
        case .unpack: return "Install pack"
        }
    }
    /// Actions that start the game (and its warm-up window).
    public var startsGame: Bool { self == .play }
}

public enum CommandBuilder {
    /// argv for /bin/bash, starting with the play script itself (play is run through bash so a lost +x bit does not matter).
    public static func arguments(bundle: PlayBundle, title: String, action: PlayAction, override: GameOverride = GameOverride()) -> [String] {
        var a = [bundle.playURL.path]
        switch action {
        case .pack: return a + ["--pack", title]
        case .exportSave: return a + ["--export-save", title]
        case .unpack(let zip): return a + ["--unpack", zip.path]
        default: break
        }
        a.append(title)
        if let g = override.game, !g.isEmpty { a += ["--game", (g as NSString).expandingTildeInPath] }
        switch override.dlc ?? "" {
        case "": break
        case "off": a.append("--no-dlc")
        case let d: a += ["--dlc", (d as NSString).expandingTildeInPath]
        }
        if action == .buildOnly { a.append("--build-only") }
        if action == .prepareOnly { a.append("--prepare-only") }
        return a
    }

    /// A copy-pasteable line for the log header and the "Copy command" menu item.
    public static func shellLine(_ args: [String]) -> String {
        args.map { s in
            s.allSatisfy({ $0.isLetter || $0.isNumber || "-_./=+:,@".contains($0) }) && !s.isEmpty ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}

/// play's exit codes (play's header and README-M5.md section 7), as a sentence for the player.
public enum PlayExit {
    public static func message(_ code: Int32, action: PlayAction) -> String {
        switch code {
        case 0: return action == .play ? "The game ended normally." : "\(action.label): done."
        case 2: return "play did not accept the options (exit 2). The log has its message."
        case 3: return "This Mac or this bundle folder cannot run it (exit 3): the log says which (Command Line Tools, quarantine, Rosetta, damaged folder)."
        case 4: return "No game found (exit 4). Put the .pkg or dump folder into the bundle's games/ folder, or choose its location."
        case 5: return "Not enough free disk space (exit 5). The first start needs about 25 GB, later starts about 5 GB."
        case 6: return "Another ./play is running (exit 6). One game at a time."
        case 7: return "The translation failed (exit 7). Starting again continues where it stopped; the log has the details."
        case 8: return "The shader preparation failed (exit 8). Starting again continues where it stopped."
        case 86: return "The memory guard stopped the game (exit 86): it needed more memory than this Mac allows."
        case 130, 143: return "Stopped. Nothing is lost: the next start continues where this one stopped."
        default: return "The game run ended with exit code \(code). The log has the details."
        }
    }
    public static func isFailure(_ code: Int32) -> Bool { !(code == 0 || code == 130 || code == 143) }
}
