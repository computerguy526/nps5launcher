// "Check my Mac": what this Mac needs before nativeps5 can run, as plain one-line answers, each failing one with a Fix.
// Pure rules over a context (home folder, environment, candidate bundle folders), so tests use fake HOME / brew prefix / bundles.
// Nothing here installs or changes anything; a Fix is a command for the player to copy or run themselves, or a place to open.
//
// What v2.0 really needs (play and README-M5.md): Apple silicon, Apple's Command Line Tools, disk space, the bundle, the player's game.
// Nothing from Homebrew and no Metal toolchain. Only the older v1.5.x compare kit (a bundle older than v2.0) needs Homebrew formulas + Metal.
//
// Test/diagnostic overrides (environment): NPS5_DOCTOR_ARCH, NPS5_DOCTOR_MACOS (e.g. 13.6), NPS5_DOCTOR_FREE_GB, NPS5_DOCTOR_NO_CLT=1,
// NPS5_DOCTOR_NO_METAL=1, NPS5_BREW_PREFIX (the only Homebrew location looked at; an empty folder = no Homebrew).
import Foundation

public enum DoctorStatus: String, Codable { case ok, problem, warn, skipped }

public struct DoctorFix: Codable, Equatable {
    public enum Kind: String, Codable { case terminal, open, chooseBundle }
    public var label: String      // the button
    public var kind: Kind
    public var command: String?   // terminal: copied, Terminal opens, the player pastes and presses Return
    public var target: String?    // open: a URL or a folder
    public var hint: String?      // one plain sentence shown under the button
    public init(label: String, kind: Kind, command: String? = nil, target: String? = nil, hint: String? = nil) {
        self.label = label; self.kind = kind; self.command = command; self.target = target; self.hint = hint
    }
}

public struct DoctorItem: Codable, Equatable, Identifiable {
    public var id: String
    public var title: String      // short, plain
    public var status: DoctorStatus
    public var detail: String     // one plain-English line
    public var fixes: [DoctorFix]
    public var kitOnly: Bool
}

public struct DoctorReport: Codable, Equatable {
    public var items: [DoctorItem]
    public var mode: String            // "v2.0" or "v1.5 kit"
    public var bundlePath: String?
    public var compat: String
    public var problems: Int { items.filter { $0.status == .problem }.count }
    public var ready: Bool { problems == 0 }

    public var text: String {
        var out = ["Check my Mac (\(mode); this launcher is made for \(compat))"]
        for i in items {
            let tag: String
            switch i.status { case .ok: tag = "[ ok ]"; case .problem: tag = "[FIX ]"; case .warn: tag = "[note]"; case .skipped: tag = "[skip]" }
            out.append("\(tag) \(i.title): \(i.detail)")
            for f in i.fixes {
                out.append("       Fix button \"\(f.label)\"" + (f.command.map { " copies: \($0)" } ?? "") + (f.target.map { " opens: \($0)" } ?? "") + (f.kind == .chooseBundle ? " (pick the folder)" : ""))
                if let h = f.hint { out.append("       (\(h))") }
            }
        }
        out.append(ready ? "Everything needed is in place." : "\(problems) thing\(problems == 1 ? "" : "s") to fix before nativeps5 can run.")
        return out.joined(separator: "\n")
    }
    public var json: String {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: (try? e.encode(self)) ?? Data(), as: UTF8.self)
    }
}

public struct DoctorContext {
    public var home: URL
    public var env: [String: String]
    public var bundles: [URL]          // candidates in order: the player's bundles, then ~/nativeps5-v2.0
    public var volumes: URL
    public var compat: Compat
    public var madeApps: [MadeApp]     // the Mac apps the launcher made (settings.json "madeApps"): one line each
    public var verifySignature: (URL) -> Bool
    public init(home: URL, env: [String: String], bundles: [URL], volumes: URL = URL(fileURLWithPath: "/Volumes"), compat: Compat = .current,
                madeApps: [MadeApp] = [], verifySignature: @escaping (URL) -> Bool = AppCheck.codesignVerifies) {
        self.home = home; self.env = env; self.bundles = bundles; self.volumes = volumes; self.compat = compat
        self.madeApps = madeApps; self.verifySignature = verifySignature
    }
    /// The real thing: HOME and the environment as they are, settings' bundles first.
    public static func live(extraBundles: [URL] = []) -> DoctorContext {
        let env = ProcessInfo.processInfo.environment
        let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory())
        let dflt = home.appendingPathComponent("nativeps5-v2.0")
        return DoctorContext(home: home, env: env, bundles: extraBundles + [dflt], madeApps: LauncherSettings.load(from: LauncherPaths.settingsFile).madeApps)
    }
}

public enum Doctor {
    public static let neededGB = 25.0
    public static let minMacOS = 14
    /// Homebrew formulas the v1.5.x compare kit uses (not needed for v2.0, whose bundle carries its own copies).
    public static let kitFormulas = ["sdl3", "sdl2-compat", "spirv-tools", "vulkan-loader"]
    public static let brewInstall = "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
    public static let setupHint = "Open START-HERE.txt on the nativeps5 drive and double-click \"Setup nativeps5.command\". It installs nativeps5 for you."

    // MARK: probes

    static func arch(_ c: DoctorContext) -> String {
        if let a = c.env["NPS5_DOCTOR_ARCH"] { return a }
        var v: Int32 = 0; var n = MemoryLayout<Int32>.size
        if sysctlbyname("hw.optional.arm64", &v, &n, nil, 0) == 0, v == 1 { return "arm64" }   // true even under Rosetta
        return "x86_64"
    }
    static func macOSMajor(_ c: DoctorContext) -> (major: Int, text: String) {
        if let s = c.env["NPS5_DOCTOR_MACOS"] { return (Int(s.split(separator: ".").first ?? "") ?? 0, s) }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return (v.majorVersion, "\(v.majorVersion).\(v.minorVersion)")
    }
    static func freeGB(_ c: DoctorContext, at url: URL) -> Double? {
        if let s = c.env["NPS5_DOCTOR_FREE_GB"], let d = Double(s) { return d }
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.path != "/" { u = u.deletingLastPathComponent() }
        guard let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]), let b = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return Double(b) / 1_000_000_000
    }
    /// Command Line Tools (or Xcode) selected and holding clang and python3. Looks at files only: asking `xcrun` on a Mac without them would pop up Apple's installer.
    static func commandLineTools(_ c: DoctorContext) -> Bool {
        if c.env["NPS5_DOCTOR_NO_CLT"] == "1" { return false }
        guard let dir = run("/usr/bin/xcode-select", ["-p"], c.env)?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty else { return false }
        return toolsComplete(developerDir: dir)
    }
    /// clang is in usr/bin (Command Line Tools) or in Toolchains/XcodeDefault.xctoolchain/usr/bin (Xcode); python3 in usr/bin of either.
    static func toolsComplete(developerDir dir: String) -> Bool {
        let fm = FileManager.default
        let bins = [dir + "/usr/bin", dir + "/Toolchains/XcodeDefault.xctoolchain/usr/bin"]
        return bins.contains { fm.isExecutableFile(atPath: $0 + "/clang") } && bins.contains { fm.isExecutableFile(atPath: $0 + "/python3") }
    }
    static func brewPrefix(_ c: DoctorContext) -> String? {
        let fm = FileManager.default
        let candidates: [String]
        if let p = c.env["NPS5_BREW_PREFIX"] { candidates = [p] } else { candidates = ["/opt/homebrew", "/usr/local"] }
        return candidates.first { fm.isExecutableFile(atPath: $0 + "/bin/brew") }
    }
    static func formulaInstalled(_ prefix: String, _ name: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "\(prefix)/opt/\(name)") || fm.fileExists(atPath: "\(prefix)/Cellar/\(name)")
    }
    static func metalToolchain(_ c: DoctorContext) -> Bool {
        if c.env["NPS5_DOCTOR_NO_METAL"] == "1" { return false }
        guard commandLineTools(c) else { return false }
        return run("/usr/bin/xcrun", ["--find", "metal"], c.env) != nil
    }
    static func run(_ exe: String, _ args: [String], _ env: [String: String]) -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var e = env; e["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"; p.environment = e
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }

    static func tilde(_ path: String, home: URL) -> String {
        path.hasPrefix(home.path) ? "~" + path.dropFirst(home.path.count) : path
    }

    // MARK: the check

    public static func check(_ c: DoctorContext) -> DoctorReport {
        var items: [DoctorItem] = []
        func add(_ id: String, _ title: String, _ s: DoctorStatus, _ detail: String, fixes: [DoctorFix] = [], kit: Bool = false) {
            items.append(DoctorItem(id: id, title: title, status: s, detail: detail, fixes: fixes, kitOnly: kit))
        }
        let bundle = c.bundles.map(PlayBundle.init(root:)).first { $0.exists }
        let verdict = bundle.map { c.compat.check(bundle: $0.root) }
        var kit = false
        if let b = bundle, case .tooOld(let v)? = verdict, v.major < 2 { kit = true; _ = b }   // an older (v1.5.x) bundle: the compare kit

        // this Mac
        if arch(c) == "arm64" { add("chip", "Apple chip", .ok, "This Mac has an Apple chip (M1 or newer).") }
        else { add("chip", "Apple chip", .problem, "nativeps5 needs a Mac with an Apple chip (M1 or newer). This is an Intel Mac, or Terminal is set to run in Rosetta, so it cannot run nativeps5.") }
        let mac = macOSMajor(c)
        if mac.major >= minMacOS { add("macos", "macOS", .ok, "macOS \(mac.text) is new enough.") }
        else { add("macos", "macOS", .problem, "macOS \(mac.text) is too old. Update to macOS \(minMacOS) or newer.",
                   fixes: [DoctorFix(label: "Open Software Update", kind: .open, target: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")]) }
        let free = freeGB(c, at: bundle?.root ?? c.home)
        if let f = free, f < neededGB {
            add("disk", "Free space", .problem, String(format: "Only %.0f GB is free. The first start of a game needs about %.0f GB; later starts about 5 GB.", f, neededGB),
                fixes: [DoctorFix(label: "Open Storage settings", kind: .open, target: "x-apple.systempreferences:com.apple.settings.Storage", hint: "Remove what you do not need, then check again.")])
        } else { add("disk", "Free space", .ok, free.map { String(format: "%.0f GB free: enough for the first start of a game (about %.0f GB).", $0, neededGB) } ?? "Free space could not be read; the first start needs about 25 GB.") }

        // Apple's developer tools
        if commandLineTools(c) { add("clt", "Apple's developer tools", .ok, "Apple's free developer tools (Command Line Tools) are installed.") }
        else {
            add("clt", "Apple's developer tools", .problem, "Apple's free developer tools are missing. nativeps5 needs them once to build your game.",
                fixes: [DoctorFix(label: "Install", kind: .terminal, command: "xcode-select --install",
                                  hint: "Terminal opens with the line copied: paste it (Cmd-V), press Return, click Install in the window that appears and wait about 5 minutes. Then check again.")])
        }

        // the old compare kit only
        if kit {
            let prefix = brewPrefix(c)
            if prefix != nil { add("brew", "Homebrew", .ok, "Homebrew (an app installer) is installed.", kit: true) }
            else {
                add("brew", "Homebrew", .problem, "Homebrew, an app installer that this older nativeps5 needs, is missing.",
                    fixes: [DoctorFix(label: "Install", kind: .terminal, command: brewInstall, hint: "Terminal opens with the line copied: paste it (Cmd-V), press Return and follow what it says. It asks for your Mac password. Then check again.")], kit: true)
            }
            for f in kitFormulas {
                if let p = prefix, formulaInstalled(p, f) { add("brew-\(f)", "Helper: \(f)", .ok, "The helper \(f) is installed.", kit: true) }
                else {
                    let brew = (prefix ?? "/opt/homebrew") + "/bin/brew"
                    add("brew-\(f)", "Helper: \(f)", .problem, prefix == nil ? "The helper \(f) is missing (install Homebrew first)." : "The helper \(f) is missing.",
                        fixes: [DoctorFix(label: "Install", kind: .terminal, command: "\(brew) install \(f)", hint: "Terminal opens with the line copied: paste it (Cmd-V) and press Return.")], kit: true)
                }
            }
            if metalToolchain(c) { add("metal", "Metal tools", .ok, "Apple's Metal shader tools are installed.", kit: true) }
            else {
                add("metal", "Metal tools", .problem, "Apple's Metal shader tools are missing. This older nativeps5 needs them to prepare graphics.",
                    fixes: [DoctorFix(label: "Install", kind: .terminal, command: "xcodebuild -downloadComponent MetalToolchain", hint: "Terminal opens with the line copied: paste it (Cmd-V) and press Return. It needs full Xcode from the App Store.")], kit: true)
            }
        } else if bundle != nil {
            add("brew", "Homebrew", .skipped, "Not needed: this nativeps5 carries everything it uses.")
        }

        // nativeps5 itself
        if let b = bundle {
            add("bundle", "nativeps5", .ok, "nativeps5 found at \(tilde(b.root.path, home: c.home)).")
            let v = verdict ?? .unknown
            let msg = c.compat.message(v)
            switch v {
            case .exact, .compatible: add("compat", "Right version", .ok, msg)
            case .tooOld: add("compat", "Right version", .problem, msg, fixes: [DoctorFix(label: "Choose another folder…", kind: .chooseBundle, hint: setupHint)])
            case .tooNew, .unknown: add("compat", "Right version", .warn, msg)
            }
            // games
            let ids = b.profiles().map(\.id)
            let have = ids.filter { b.findGame($0, volumes: c.volumes) != nil }
            if !have.isEmpty { add("games", "Your game files", .ok, "Game files found for \(have.count) of \(ids.count) games.") }
            else {
                add("games", "Your game files", .problem, "No game files found yet. Copy your own game (its .pkg file, or its folder) into the games folder of nativeps5. The launcher never supplies games.",
                    fixes: [DoctorFix(label: "Open the games folder", kind: .open, target: b.root.appendingPathComponent("games").path, hint: "Drag your game's .pkg file in here, then check again.")])
            }
        } else {
            add("bundle", "nativeps5", .problem, "nativeps5 was not found on this Mac. \(setupHint) If you already have it, choose its folder.",
                fixes: [DoctorFix(label: "Choose the folder…", kind: .chooseBundle, hint: "The folder that contains the file named play.")])
            add("compat", "Right version", .skipped, "Checked once nativeps5 is found.")
            add("games", "Your game files", .skipped, "Checked once nativeps5 is found.")
        }
        // Mac apps made by "Make Mac app": present, signature OK, game found, up to date
        for a in c.madeApps {
            let b = PlayBundle(root: URL(fileURLWithPath: (a.bundle as NSString).expandingTildeInPath))
            let r = AppCheck.check(a, fingerprint: b.exists ? RuntimeFingerprint.fromEngine(bundle: b, title: a.title) : nil,
                                   supportRoot: c.home.appendingPathComponent("Library/Application Support/nativeps5"), verifySignature: c.verifySignature)
            let id = "app-\(a.title)", title = "Mac app: \(a.name)", where_ = tilde(a.path, home: c.home)
            if !r.present { add(id, title, .problem, "The app is gone from \(where_). Make it again from the game's page (Make Mac app).") }
            else if r.signatureOK != true { add(id, title, .problem, "The app at \(where_) has a damaged signature, so macOS may refuse to open it. Make it again (Rebuild app).") }
            else if r.gameFound == false { add(id, title, .warn, "The app at \(where_) is fine, but the game files it points at were not found (a drive that is not connected, or the game was moved). Connect the drive, or make the app again.") }
            else if r.staleness.needsRebuild { add(id, title, .warn, "The app at \(where_) works, but was made from an older nativeps5 (\(r.staleness.reasons.joined(separator: ", "))). Press Rebuild app on the game's page.") }
            else if let note = r.gameNote { add(id, title, .ok, "The app at \(where_) is there and signed. \(note)") }
            else { add(id, title, .ok, "The app at \(where_) is there, signed, and finds its game.") }
        }
        let mode = kit ? "v1.5 compare kit" : "v2.0"
        return DoctorReport(items: items, mode: mode, bundlePath: bundle?.root.path, compat: c.compat.summary)
    }
}
