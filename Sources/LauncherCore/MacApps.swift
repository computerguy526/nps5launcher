// "Make Mac app": a game as a normal Mac app, made by the engine (tools/pack_standalone_app.py in the bundle's nativeps5 copy).
// The launcher only calls the engine with --json and reads its last JSON line. Contract:
//   success  {"ok":true,"app":"<abs path>","title":"<id>","name":"<game name>","runtime":"keel","libs":{"keel_gpu":"<sha12>","libnps5_gpu":"<sha12>"},"profile_sha":"<sha12>","warnings":[...]}
//   refusal  {"ok":false,"title":"<id>","error":"<code>","message":"<plain words>"}   codes: not_built not_prepared no_overlay game_missing env_cap sign_failed
// Exit code 0 iff ok. The launcher remembers each made app (settings.json "madeApps") and marks it "rebuild app" when the bundle's runtime libs or the
// game's profile are no longer the ones the app was made from.
import Foundation

public enum AppRefusal: String, Codable, Equatable, CaseIterable {
    case notBuilt = "not_built", notPrepared = "not_prepared", noOverlay = "no_overlay", gameMissing = "game_missing", envCap = "env_cap", signFailed = "sign_failed"
    case other
}

public struct MadeApp: Codable, Equatable, Identifiable {
    public var title: String            // PPSA id
    public var name: String
    public var path: String             // the .app
    public var bundle: String           // the bundle (folder with ./play) it was made from
    public var runtime: String?
    public var keelGpu: String?         // sha12 of the runtime libs inside the app, as the engine reported
    public var libnps5Gpu: String?
    public var profileSha: String?
    public var made: Date?
    public var id: String { "\(bundle)|\(title)" }
    public init(title: String, name: String, path: String, bundle: String, runtime: String? = nil, keelGpu: String? = nil, libnps5Gpu: String? = nil, profileSha: String? = nil, made: Date? = nil) {
        self.title = title; self.name = name; self.path = path; self.bundle = bundle; self.runtime = runtime
        self.keelGpu = keelGpu; self.libnps5Gpu = libnps5Gpu; self.profileSha = profileSha; self.made = made
    }
    public static let knownKeys: Set<String> = ["title", "name", "path", "bundle", "runtime", "keelGpu", "libnps5Gpu", "profileSha", "made"]
}

public enum AppMakeOutcome: Equatable {
    case made(MadeApp, warnings: [String])
    case refused(AppRefusal, message: String)
    case unreadable(String)             // no JSON answer: the log has the details
}

public enum AppMaker {
    /// The last line of `text` that is a JSON object with an "ok" field (a log may hold progress lines and stderr around it).
    public static func parse(_ text: String, exit code: Int32, bundle: String, title: String, now: Date = Date()) -> AppMakeOutcome {
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).reversed() {
            let s = line.trimmingCharacters(in: .whitespaces)
            guard s.hasPrefix("{"), let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], let ok = d["ok"] as? Bool else { continue }
            if ok && code == 0 {
                guard let app = d["app"] as? String, !app.isEmpty else { return .unreadable("The app maker said ok but gave no app path.") }
                let libs = d["libs"] as? [String: Any]
                let m = MadeApp(title: (d["title"] as? String) ?? title, name: (d["name"] as? String) ?? title, path: app, bundle: bundle, runtime: d["runtime"] as? String,
                                keelGpu: libs?["keel_gpu"] as? String, libnps5Gpu: libs?["libnps5_gpu"] as? String, profileSha: d["profile_sha"] as? String, made: now)
                return .made(m, warnings: (d["warnings"] as? [Any])?.compactMap { $0 as? String } ?? [])
            }
            let msg = (d["message"] as? String) ?? "The app maker refused (\((d["error"] as? String) ?? "no reason given"))."
            return .refused(AppRefusal(rawValue: (d["error"] as? String) ?? "") ?? .other, message: msg)
        }
        return .unreadable("The app maker gave no answer the launcher can read (exit \(code)). The log has the details.")
    }

    public static func engineURL(_ b: PlayBundle) -> URL { b.root.appendingPathComponent("nativeps5/tools/pack_standalone_app.py") }
    public static let stableRoot = "/Users/Shared/nps5-bundle"

    /// The path an app should know the bundle by: the stable link when it points at this bundle (as ./play does), else the real folder.
    public static func effectiveRoot(_ b: PlayBundle, link: String = stableRoot) -> String {
        let real = b.root.resolvingSymlinksInPath().path
        if FileManager.default.fileExists(atPath: link), URL(fileURLWithPath: link).resolvingSymlinksInPath().path == real { return link }
        return b.root.path
    }

    /// argv for /usr/bin/python3 (no `--to`: the engine's default folder, ~/Applications/nativeps5/).
    public static func arguments(bundle: PlayBundle, title: String, game: URL, to: URL? = nil) -> [String] {
        var a = [engineURL(bundle).path, game.path, "--title", title, "--json"]
        if let t = to { a += ["--to", t.path] }
        return a
    }

    /// What ./play gives its tools: its PATH and NPS5_ROOT, and nothing else of NPS5_*/KYTY_* (a stranger's environment must not steer the engine).
    public static func environment(bundle: PlayBundle, base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let root = effectiveRoot(bundle)
        var e: [String: String] = [:]
        for k in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL"] { if let v = base[k] { e[k] = v } }
        e["NPS5_ROOT"] = root
        e["PATH"] = "\(root)/bin:\(root)/ps5recomp/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        return e
    }

    /// Plain words for the refusal codes the engine has (its own message is shown first; this is the "what to do next" line).
    public static func advice(_ r: AppRefusal) -> String? {
        switch r {
        case .notBuilt: return "Press First start (or Build only) first."
        case .notPrepared: return "Press Prepare shaders first."
        case .gameMissing: return "Check the game location below."
        default: return nil
        }
    }

    /// Why the button is off, or nil when it can be pressed.
    public static func disabledReason(built: Bool, shaders: ShaderCache, hasGame: Bool, hasEngine: Bool, busy: Bool) -> String? {
        if !hasEngine { return "This bundle has no app maker: it needs nativeps5 v2.0.1 or newer." }
        if busy { return "Another job is running. Wait for it to finish." }
        if !built { return "Build the game first (First start or Build only)." }
        if !hasGame { return "The game files were not found. Choose the game location below." }
        switch shaders {
        case .prepared: return nil
        case .notPrepared: return "Prepare the shaders first (Prepare shaders)."
        case .unknown: return "Checking whether the shaders are prepared…"
        }
    }
}

/// What a bundle's runtime and a game's profile look like now (sha12 of the files the engine bakes into an app). nil = cannot tell.
public struct RuntimeFingerprint: Equatable {
    public var keelGpu: String?
    public var libnps5Gpu: String?
    public var profileSha: String?
    public init(keelGpu: String? = nil, libnps5Gpu: String? = nil, profileSha: String? = nil) { self.keelGpu = keelGpu; self.libnps5Gpu = libnps5Gpu; self.profileSha = profileSha }

    public static func parse(_ text: String) -> RuntimeFingerprint? {
        struct Reply: Decodable {
            let ok: Bool
            let libs: [String: String]?
            let profile_sha: String?
        }
        let decoder = JSONDecoder()
        for line in text.split(whereSeparator: { $0.isNewline }).reversed() {
            guard let r = try? decoder.decode(Reply.self, from: Data(line.utf8)) else { continue }
            guard r.ok else { return nil }
            return RuntimeFingerprint(keelGpu: r.libs?["keel_gpu"], libnps5Gpu: r.libs?["libnps5_gpu"], profileSha: r.profile_sha)
        }
        return nil
    }

    public static func fromEngine(bundle: PlayBundle, title: String,
                                  run: ([String], [String: String], URL) -> (code: Int32, out: String)? = runPython) -> RuntimeFingerprint {
        let engine = AppMaker.engineURL(bundle)
        guard FileManager.default.fileExists(atPath: engine.path),
              let r = run([engine.path, "--fingerprint", "--json", "--title", title], AppMaker.environment(bundle: bundle), bundle.root),
              r.code == 0, let fp = parse(r.out) else { return RuntimeFingerprint() }
        return fp
    }

    public static func runPython(_ args: [String], _ env: [String: String], _ cwd: URL) -> (code: Int32, out: String)? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = args; p.environment = env; p.currentDirectoryURL = cwd
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let killer = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        guard p.terminationReason == .exit else { return nil }
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // LibraryModel still calls current.
    public static func current(bundle: PlayBundle, title: String) -> RuntimeFingerprint {
        fromEngine(bundle: bundle, title: title)
    }
}

public enum AppStaleness: Equatable {
    case current, stale([String]), unknown
    public var needsRebuild: Bool { if case .stale = self { return true }; return false }
    public var reasons: [String] { if case .stale(let r) = self { return r }; return [] }
}

public extension MadeApp {
    /// Stale = a value we know for both sides differs. A side we cannot read (nil) never makes it stale.
    func staleness(against now: RuntimeFingerprint) -> AppStaleness {
        var why: [String] = []
        func differ(_ mine: String?, _ cur: String?) -> Bool { if let m = mine, let c = cur, !m.isEmpty, !c.isEmpty { return m != c }; return false }
        if differ(keelGpu, now.keelGpu) { why.append("the graphics runtime changed") }
        if differ(libnps5Gpu, now.libnps5Gpu) { why.append("the graphics layer changed") }
        if differ(profileSha, now.profileSha) { why.append("the game's settings changed") }
        if !why.isEmpty { return .stale(why) }
        let known = [(keelGpu, now.keelGpu), (libnps5Gpu, now.libnps5Gpu), (profileSha, now.profileSha)].contains { $0.0 != nil && $0.1 != nil }
        return known ? .current : .unknown
    }
}

/// "Check my Mac": one line per made app.
public struct AppCheck: Equatable {
    public var present: Bool
    public var signatureOK: Bool?       // nil: not checked (app missing)
    public var gameFound: Bool?         // nil: the app records no game path
    public var gameNote: String?
    public var staleness: AppStaleness
    public var ok: Bool { present && signatureOK == true && gameFound != false }

    public static let supportRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/nativeps5")

    public static func gamePaths(launchEnv text: String, support: URL? = nil, contents: URL? = nil) -> [String] {
        var out: [String] = []
        for line in text.split(separator: "\n") {
            for k in ["PS4_APP_DIR", "NPS5_APP0_DIR", "NPS5_PKG", "NPS5_GAME"] where line.hasPrefix(k + "=") {
                var v = String(line.dropFirst(k.count + 1)).trimmingCharacters(in: .whitespaces)
                if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" { v = String(v.dropFirst().dropLast()) }
                if let support { v = v.replacingOccurrences(of: "${SUPPORT}", with: support.path) }
                if let contents { v = v.replacingOccurrences(of: "${CONTENTS}", with: contents.path) }
                if !v.isEmpty { out.append(v) }
            }
        }
        return out
    }

    private struct Game: Decodable {
        let kind: String
        let title, path, pkg: String?
        let size: Int64?

        static func read(_ url: URL) -> Game? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Game.self, from: data)
        }

        func matches(_ title: String, identity: Game?) -> Bool {
            let expected = identity ?? self
            guard kind == expected.kind, (self.title ?? title) == title, (expected.title ?? title) == title,
                  let path = path ?? pkg, path.hasPrefix("/") else { return false }
            let url = URL(fileURLWithPath: path)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]) else { return false }
            switch kind {
            case "package":
                guard info.isRegularFile == true, let size = info.fileSize else { return false }
                return Int64(size) == expected.size
            case "folder":
                guard info.isDirectory == true else { return false }
                let param = url.appendingPathComponent("sce_sys/param.json")
                return !FileManager.default.fileExists(atPath: param.path) || (try? String(contentsOf: param, encoding: .utf8).contains(title)) == true
            default: return false
            }
        }
    }

    public static func check(_ app: MadeApp, fingerprint: RuntimeFingerprint?, supportRoot: URL = AppCheck.supportRoot,
                             verifySignature: (URL) -> Bool = AppCheck.codesignVerifies) -> AppCheck {
        let url = URL(fileURLWithPath: app.path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return AppCheck(present: false, signatureOK: nil, gameFound: nil, staleness: .unknown)
        }
        let contents = url.appendingPathComponent("Contents"), support = supportRoot.appendingPathComponent(app.title)
        let env = (try? String(contentsOf: contents.appendingPathComponent("Resources/launch.env"), encoding: .utf8)) ?? ""
        let paths = gamePaths(launchEnv: env, support: support, contents: contents)
        var found: Bool? = paths.isEmpty ? nil : paths.contains { FileManager.default.fileExists(atPath: $0) }
        var note: String?
        if found != true {
            let identity = Game.read(contents.appendingPathComponent("Resources/game-identity.json"))
            let saved = Game.read(support.appendingPathComponent("game.json"))
            if saved?.path != nil || identity?.path != nil || identity?.pkg != nil { found = false }
            if saved?.matches(app.title, identity: identity) == true || identity?.matches(app.title, identity: nil) == true {
                found = true; note = "The game files are not where the app first saw them; the app will find them when it starts."
            }
        }
        return AppCheck(present: true, signatureOK: verifySignature(url), gameFound: found, gameNote: note, staleness: fingerprint.map { app.staleness(against: $0) } ?? .unknown)
    }

    public static func codesignVerifies(_ url: URL) -> Bool {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["--verify", "--strict", url.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit(); return p.terminationStatus == 0
    }
}
