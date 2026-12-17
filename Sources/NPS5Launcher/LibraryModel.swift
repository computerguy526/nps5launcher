import AppKit
import SwiftUI
import LauncherCore

/// A running play invocation.
struct Job {
    let titleID: String
    let titleName: String
    let action: PlayAction
    let process: PlayProcess
    var parser: ProgressParser
    var offset: UInt64 = 0
}

struct JobResult: Identifiable {
    let id = UUID()
    let titleName: String
    let action: PlayAction
    let code: Int32
    let message: String
    let log: URL
    var appPath: URL? = nil          // Make Mac app: the app that was made (Show in Finder / Add to Dock)
    var warnings: [String] = []
}

/// The "where and how" sheet that Play opens when nothing is saved for the game (or it is asked every time).
struct LaunchSheet: Identifiable {
    let id = UUID()
    let titleID: String
    let titleName: String
    let reason: LaunchAsk
    var draft: LaunchDraft
}

enum LibraryFilter: String, CaseIterable { case all = "All", installed = "Installed", elsewhere = "Found elsewhere" }

final class CancelFlag: @unchecked Sendable {
    private let l = NSLock(); private var v = false
    func set(_ x: Bool) { l.lock(); v = x; l.unlock() }
    func get() -> Bool { l.lock(); defer { l.unlock() }; return v }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published var settings: LauncherSettings
    @Published private(set) var titles: [Title] = []
    @Published private(set) var art: [String: ArtSet] = [:]
    @Published private(set) var caps = PlayCapabilities()
    @Published private(set) var bundleOK = false
    @Published private(set) var compat: CompatVerdict?        // this bundle against Compat.current (nil: no bundle)
    @Published var showDoctor = false
    @Published private(set) var busyPID: pid_t?
    @Published private(set) var loading = false
    @Published var selection: String?
    @Published var showDetail = true
    @Published var filter: LibraryFilter = .all
    @Published var search = ""
    @Published private(set) var job: Job?
    @Published var result: JobResult?
    @Published var launchSheet: LaunchSheet?
    @Published private(set) var scan = ScanResult()
    @Published private(set) var scanning = false
    @Published private(set) var scanProgress = ""
    @Published var notice: String?          // a one-line answer to an action in the Builds & sources section
    @Published var tick = Date()           // drives elapsed-time labels
    @Published private(set) var appState: [String: AppStaleness] = [:]   // made apps of this bundle by title: current / stale ("Rebuild app") / unknown
    @Published private(set) var appMissing = Set<String>()                // titles whose made app is no longer on disk
    @Published var dockHint: String?        // the one line after "Add to Dock" (the player drags the app)
    var columns = 4                        // set by the grid from its width (keyboard / pad move by real rows)

    private let settingsURL: URL
    private let persist: Bool
    private var images: [URL: NSImage] = [:]
    private var timer: Timer?
    private var probing = Set<String>()
    private let cancelFlag = CancelFlag()
    private var mountObservers: [NSObjectProtocol] = []
    private var baseTitles: [Title] = []
    private let scanCacheURL: URL
    let volumes: URL

    init(settingsURL: URL = LauncherPaths.settingsFile, persist: Bool = true, volumes: URL = URL(fileURLWithPath: "/Volumes"), scanCache: URL = LauncherPaths.scanCache) {
        self.settingsURL = settingsURL
        self.scanCacheURL = scanCache
        if let r = ScanStore.load(scanCache) { scan = r }
        self.persist = persist
        self.volumes = volumes
        settings = LauncherSettings.load(from: settingsURL)
    }

    var bundleRef: BundleRef { settings.currentBundle }
    var bundle: PlayBundle { PlayBundle(root: bundleRef.url) }

    var visibleTitles: [Title] {
        var t = titles
        if filter == .installed { t = t.filter { $0.playable } }
        else if filter == .elsewhere { t = t.filter { $0.found > 0 } }
        else if !settings.showMissing { t = t.filter { $0.state != .notInstalled } }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { t = t.filter { $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) } }
        // ready first, then first start, then not installed; by name inside a group
        let rank: [TitleState: Int] = [.ready: 0, .needsShaders: 1, .needsFirstStart: 2, .foundElsewhere: 3, .notInstalled: 4]
        return t.sorted { (rank[$0.state]!, $0.name.lowercased()) < (rank[$1.state]!, $1.name.lowercased()) }
    }
    var selected: Title? { titles.first { $0.id == selection } }

    /// The hide rules in force: empty while "Show hidden games" is on.
    var hiddenRules: HiddenRules { settings.showHidden ? HiddenRules() : settings.hiddenRules }
    func isHidden(_ id: String) -> Bool { settings.isHidden(title: id) }
    /// "Hide from library" / "Unhide": a settings change only, nothing on disk is touched. Unhiding rescans (from the cache) to bring the found items back.
    func setHidden(_ id: String, _ hidden: Bool) {
        if hidden { settings.hide(title: id) } else { settings.unhide(title: id) }
        saveSettings(); refresh(); rescan()
    }
    func unhidePath(_ p: String) { settings.unhide(path: p); saveSettings(); refresh(); rescan() }

    func saveSettings() {
        guard persist else { return }
        do { try settings.save(to: settingsURL) } catch { Log.write("settings: cannot save: \(error.localizedDescription)") }
    }

    // MARK: discovery

    func refresh() {
        let b = bundle, s = settings, ref = bundleRef, vols = volumes
        loading = true
        Task.detached(priority: .userInitiated) {
            let found = b.exists ? b.titles(settings: s, bundleRef: ref, volumes: vols) : []
            let help = b.exists ? Self.helpText(b) : ""
            let busy = b.exists ? b.busyPID() : nil
            var arts: [String: ArtSet] = [:]
            for t in found {
                let cover = s.override(bundle: ref, title: t.id).cover.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
                arts[t.id] = ArtLocator.resolve(bundle: b, title: t, cover: cover).art
            }
            let a = arts
            await MainActor.run { self.apply(found, help: help, busy: busy, arts: a, ok: b.exists) }
        }
    }

    /// Synchronous discovery (snapshot mode, tests of the view).
    func refreshNow(probe: Bool = false) {
        let b = bundle
        let found = b.exists ? b.titles(settings: settings, bundleRef: bundleRef, volumes: volumes) : []
        var arts: [String: ArtSet] = [:]
        for t in found {
            let cover = override(t.id).cover.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            arts[t.id] = ArtLocator.resolve(bundle: b, title: t, cover: cover).art
        }
        apply(found, help: b.exists ? Self.helpText(b) : "", busy: b.exists ? b.busyPID() : nil, arts: arts, ok: b.exists, probe: probe)
    }

    private func apply(_ found: [Title], help: String, busy: pid_t?, arts: [String: ArtSet], ok: Bool, probe: Bool = true) {
        // keep a known shader state across refreshes (the probe is slow); a rebuilt app is probed again
        let old = Dictionary(uniqueKeysWithValues: titles.map { ($0.id, $0) })
        var found = settings.showHomebrew ? found : found.filter { !HomebrewFilter.isHomebrew(id: $0.id) }
        found = hiddenRules.filter(found)
        baseTitles = found.map { var t = $0; if let o = old[t.id], o.built, t.built { t.shaders = o.shaders }; return t }
        titles = ok ? hiddenRules.filter(FoundMerge.merge(baseTitles, scan: scan, bundle: bundle.root)) : baseTitles
        caps = PlayCapabilities(helpText: help)
        busyPID = busy
        art = arts
        bundleOK = ok
        compat = ok ? Compat.current.check(bundle: bundle.root) : nil
        refreshApps()
        loading = false
        if selection == nil || !titles.contains(where: { $0.id == selection }) { selection = visibleTitles.first?.id }
        Log.write("bundle \(bundle.root.path): \(ok ? "\(titles.count) titles (\(titles.filter { $0.state != .notInstalled }.count) installed, \(titles.filter(\.built).count) built)" : "no ./play here"); pack \(caps.pack ? "yes" : "no")")
        if probe { for t in titles where t.built && t.shaders == .unknown { probeShaders(t.id) } }
    }

    nonisolated static func helpText(_ b: PlayBundle) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [b.playURL.path, "--help"]
        p.currentDirectoryURL = b.root
        let out = Pipe(); p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }

    private func probeShaders(_ id: String) {
        guard !probing.contains(id), job == nil else { return }
        probing.insert(id)
        let b = bundle
        Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ShaderProbe.arguments(bundle: b, title: id)
            let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
            var state = ShaderCache.unknown
            if (try? p.run()) != nil {
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: killer)
                let d = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit(); killer.cancel()
                state = ShaderProbe.parse(output: String(decoding: d, as: UTF8.self), exitCode: p.terminationStatus)
            }
            let st = state
            await MainActor.run {
                self.probing.remove(id)
                if let i = self.titles.firstIndex(where: { $0.id == id }) { self.titles[i].shaders = st }
            }
        }
    }

    // MARK: images

    func image(_ url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let i = images[url] { return i }
        let i = NSImage(contentsOf: url)
        images[url] = i
        return i
    }
    /// The art for a title: what discovery resolved, else what the cache already holds (so the first paint has covers before any scan).
    func artFor(_ id: String) -> ArtSet {
        let a = art[id] ?? ArtSet()
        if a.front != nil && a.backdrop != nil { return a }
        let c = ArtLocator.cachedOnly(id)
        return ArtSet(front: a.front ?? c.front, backdrop: a.backdrop ?? c.backdrop)
    }
    func front(_ id: String) -> NSImage? { image(artFor(id).front) }
    func backdrop(_ id: String) -> NSImage? { image(artFor(id).backdrop) ?? image(artFor(id).front) }

    // MARK: overrides

    func override(_ id: String) -> GameOverride { settings.override(bundle: bundleRef, title: id) }
    func setOverride(_ id: String, _ change: (inout GameOverride) -> Void) {
        var o = override(id); change(&o)
        settings.setOverride(o, bundle: bundleRef, title: id)
        saveSettings(); images.removeAll(); refresh()
    }

    // MARK: jobs

    var canStart: Bool { job == nil && busyPID == nil && bundleOK }

    /// Play with the display question: the saved choice starts at once; none saved, "Ask every time", a missing display or
    /// forceAsk (Option-click, long-press) opens the sheet first. Only .play asks; every other action starts as before.
    func requestPlay(_ id: String, forceAsk: Bool = false) {
        guard launchSheet == nil, let t = titles.first(where: { $0.id == id }), t.playable, t.runBundle != nil ? (job == nil) : canStart else { NSSound.beep(); return }
        let displays = Displays.current()
        switch LaunchPolicy.resolve(override(id), displays: displays, forceAsk: forceAsk) {
        case .launch(let c): start(.play, id, launch: c)
        case .ask(let why): launchSheet = LaunchSheet(titleID: id, titleName: t.name, reason: why, draft: LaunchDraft(displays: displays, start: LaunchPolicy.effective(override(id), displays: displays)))
        }
    }
    /// The sheet's answer: remember it (optional) and start. skip = the defaults (80 % window, main screen), nothing saved.
    func confirmLaunch(skip: Bool = false) {
        guard let sheet = launchSheet else { return }
        launchSheet = nil
        let displays = sheet.draft.displays
        if skip { start(.play, sheet.titleID, launch: .default, displays: displays); return }
        let c = sheet.draft.choice
        if sheet.draft.remember { setOverride(sheet.titleID) { LaunchPolicy.remember(c, displays: displays, in: &$0) } }
        start(.play, sheet.titleID, launch: c, displays: displays)
    }
    func cancelLaunch() { launchSheet = nil }

    /// `using`: another bundle's own ./play (an old build's bundle); nil = the bundle shown.
    func start(_ action: PlayAction, _ id: String, launch: LaunchChoice? = nil, displays: [DisplayInfo]? = nil, using given: PlayBundle? = nil) {
        // a working build found elsewhere runs with its own bundle's play
        let other = given ?? titles.first(where: { $0.id == id })?.runBundle.map { PlayBundle(root: URL(fileURLWithPath: $0)) }.flatMap { $0.root == self.bundle.root ? nil : $0 }
        let bundle = other ?? self.bundle
        if other != nil { guard job == nil, bundle.busyPID() == nil, bundle.exists else { NSSound.beep(); return } }
        else { guard canStart else { NSSound.beep(); return } }
        guard let t = titles.first(where: { $0.id == id }) ?? (action != .play || other != nil ? Title(id: id, name: id) : nil) else { NSSound.beep(); return }
        let ds = displays ?? (action == .play ? Displays.current() : [])
        let ov = other == nil ? override(id) : settings.override(bundle: BundleRef(path: bundle.root.path), title: id)
        let choice = action == .play ? (launch ?? LaunchPolicy.effective(ov, displays: ds)) : nil
        let args = CommandBuilder.arguments(bundle: bundle, title: id, action: action, override: ov, launch: choice, displays: ds)
        let logName: String
        if case .unpack = action { logName = "unpack" } else { logName = id }
        let log = LauncherPaths.logs.appendingPathComponent("\(logName).log")
        let header = "# NPS5 Launcher \(ISO8601DateFormatter().string(from: Date())): \(action.label)\n# \(CommandBuilder.shellLine(["/bin/bash"] + args))"
        do {
            let p = try PlayProcess(executable: "/bin/bash", args: args, cwd: bundle.root, log: log, header: header) { [weak self] code in
                self?.finished(code)
            }
            job = Job(titleID: id, titleName: t.name, action: action, process: p, parser: ProgressParser())
            result = nil
            Log.write("started \(action.label) \(id) pid \(p.pid), log \(log.path)")
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        } catch {
            result = JobResult(titleName: t.name, action: action, code: -1, message: error.localizedDescription, log: log)
        }
    }

    /// "Make Mac app": the engine (tools/pack_standalone_app.py of this bundle) with --json, in the bundle's own PATH/NPS5_ROOT, as a job with the same progress card.
    func makeApp(_ id: String) {
        guard canStart, let t = titles.first(where: { $0.id == id }) else { NSSound.beep(); return }
        let b = bundle
        guard let game = t.gameLocation, FileManager.default.fileExists(atPath: AppMaker.engineURL(b).path) else { NSSound.beep(); return }
        let log = LauncherPaths.logs.appendingPathComponent("\(id)-app.log")
        let args = AppMaker.arguments(bundle: b, title: id, game: game)
        let header = "# NPS5 Launcher \(ISO8601DateFormatter().string(from: Date())): Make Mac app\n# \(CommandBuilder.shellLine(["/usr/bin/python3"] + args))"
        do {
            let p = try PlayProcess(executable: "/usr/bin/python3", args: args, cwd: b.root, log: log, header: header, environment: AppMaker.environment(bundle: b)) { [weak self] code in
                self?.finished(code)
            }
            var parser = ProgressParser(); parser.begin(.makingApp)
            job = Job(titleID: id, titleName: t.name, action: .makeApp, process: p, parser: parser)
            result = nil; dockHint = nil
            Log.write("started Make Mac app \(id) pid \(p.pid), log \(log.path)")
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        } catch {
            result = JobResult(titleName: t.name, action: .makeApp, code: -1, message: error.localizedDescription, log: log)
        }
    }

    private func finishedMakeApp(_ j: Job, code: Int32) {
        let text = (try? String(contentsOf: j.process.log, encoding: .utf8)) ?? ""
        let ref = bundleRef
        var r = JobResult(titleName: j.titleName, action: .makeApp, code: code, message: "", log: j.process.log)
        switch AppMaker.parse(text, exit: code, bundle: ref.path, title: j.titleID) {
        case .made(let app, let warnings):
            settings.remember(app); saveSettings()
            r = JobResult(titleName: j.titleName, action: .makeApp, code: 0, message: "The app is ready: \((app.path as NSString).abbreviatingWithTildeInPath)", log: j.process.log,
                          appPath: URL(fileURLWithPath: app.path), warnings: warnings)
        case .refused(let why, let message):
            r = JobResult(titleName: j.titleName, action: .makeApp, code: code == 0 ? 1 : code, message: [message, AppMaker.advice(why)].compactMap { $0 }.joined(separator: " "), log: j.process.log)
        case .unreadable(let m):
            r = JobResult(titleName: j.titleName, action: .makeApp, code: code == 0 ? 1 : code, message: m, log: j.process.log)
        }
        result = r
        refreshApps()
    }

    /// Which made apps of this bundle are still there and still match the bundle's runtime + the game's profile (hashing the libs: off the main thread).
    func refreshApps() {
        let b = bundle, mine = settings.madeApps.filter { $0.bundle == bundleRef.path }
        Task.detached(priority: .utility) {
            var st: [String: AppStaleness] = [:], gone = Set<String>()
            for a in mine {
                if !FileManager.default.fileExists(atPath: a.path) { gone.insert(a.title); continue }
                st[a.title] = a.staleness(against: RuntimeFingerprint.current(bundle: b, title: a.title))
            }
            let (s2, g2) = (st, gone)
            await MainActor.run { self.appState = s2; self.appMissing = g2 }
        }
    }
    func madeApp(_ id: String) -> MadeApp? { settings.madeApp(bundle: bundleRef, title: id) }

    /// "Add to Dock": nothing in the Dock's settings is edited. The app is shown in Finder and the player drags it onto the Dock.
    func addToDock(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dockHint = "Drag the app from the Finder window onto the Dock. Nothing was changed for you."
    }

    private func poll() {
        tick = Date()
        guard var j = job else { return }
        let (text, off) = PlayProcess.readTail(j.process.log, from: j.offset)
        if !text.isEmpty { j.parser.feed(text); j.offset = off; job = j }
    }

    private func finished(_ code: Int32) {
        poll()
        timer?.invalidate(); timer = nil
        guard let j = job else { return }
        Log.write("finished \(j.action.label) \(j.titleID): exit \(code)")
        if j.action == .makeApp { job = nil; timer = nil; images.removeAll(); finishedMakeApp(j, code: code); refresh(); return }
        result = JobResult(titleName: j.titleName, action: j.action, code: code, message: PlayExit.message(code, action: j.action), log: j.process.log)
        job = nil
        images.removeAll()
        // a finished build or prepare changes what the probe would say
        if let i = titles.firstIndex(where: { $0.id == j.titleID }) { titles[i].shaders = .unknown }
        refresh()
    }

    func stop() { job?.process.stop() }

    /// "Use a frame from my last play": the picked mid-run frame, cropped square, becomes this game's cover.
    func hasFrames(_ id: String) -> Bool { !FrameArt.frames(bundle: bundle, title: id).isEmpty }
    func useFrameCover(_ id: String) {
        guard let f = FrameArt.pick(FrameArt.frames(bundle: bundle, title: id)) else { NSSound.beep(); return }
        let out = LauncherPaths.artCache.appendingPathComponent(id).appendingPathComponent("frame-cover-\(Int(Date().timeIntervalSince1970)).png")
        guard FrameArt.write(f, crop: .square, to: out) else { NSSound.beep(); return }
        setOverride(id) { $0.cover = out.path }
    }

    // MARK: builds and sources (the scan)

    var scanRoots: [ScanRoot] {
        ScanRoots.automatic(volumes: volumes, extra: settings.bundles.map { $0.url.path }, user: settings.searchLocations.map(\.root), off: Set(settings.searchOff))
    }

    /// Background scan: Spotlight, then the bounded walk of every enabled root. Cached results show at once; the rescan only re-reads what changed.
    func rescan(full: Bool = false) {
        guard !scanning else { return }
        scanning = true; cancelFlag.set(false); scanProgress = "Starting"
        let roots = scanRoots, cache = full ? [] : scan.items, url = scanCacheURL, persistCache = persist, flag = cancelFlag
        Task.detached(priority: .utility) { [weak self] in
            let r = BuildScanner().scan(roots: roots, cache: cache, progress: { p in Task { @MainActor in self?.scanProgress = p } }, isCancelled: { flag.get() })
            if persistCache { ScanStore.save(r, to: url) }
            await MainActor.run { self?.applyScan(r) }
        }
    }
    func applyScan(_ r: ScanResult) {
        scan = hiddenRules.filter(settings.showHomebrew ? r : HomebrewFilter.filter(r)); scanning = false; scanProgress = ""
        titles = bundleOK ? hiddenRules.filter(FoundMerge.merge(baseTitles, scan: scan, bundle: bundle.root)) : baseTitles
        if selection == nil || !titles.contains(where: { $0.id == selection }) { selection = visibleTitles.first?.id }
        resolveFoundArt()
        Log.write("scan: \(r.items.count) items in \(String(format: "%.1f", r.seconds)) s (\(r.reused) from cache)")
    }
    func cancelScan() { cancelFlag.set(true) }

    /// The same, on the calling thread (snapshot mode).
    func resolveFoundArtNow() {
        for t in titles where artFor(t.id).front == nil || artFor(t.id).backdrop == nil {
            let cur = artFor(t.id)
            let a = ArtLocator.fill(cur, items: scan.items(for: t.id), title: t.id, runBundle: t.runBundle.map { PlayBundle(root: URL(fileURLWithPath: $0)) })
            if a != cur { art[t.id] = a }
        }
        images.removeAll()
    }

    /// Covers for every entry, whatever source the scan found (dump, .pkg, a built app), filled in the background and cached.
    func resolveFoundArt() {
        let need = titles.filter { artFor($0.id).front == nil || artFor($0.id).backdrop == nil }.map { t in
            (t.id, artFor(t.id), scan.items(for: t.id), t.runBundle.map { PlayBundle(root: URL(fileURLWithPath: $0)) })
        }
        guard !need.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            var got: [String: ArtSet] = [:]
            for (id, cur, items, rb) in need {
                let a = ArtLocator.fill(cur, items: items, title: id, runBundle: rb)
                if a != cur { got[id] = a }
            }
            let result = got
            await MainActor.run {
                guard let self, !result.isEmpty else { return }
                for (k, v) in result { self.art[k] = v }
                self.images.removeAll()
            }
        }
    }

    /// A drive that mounts may hold builds: scan again shortly after (the volume needs a moment to be readable).
    func watchVolumes() {
        guard mountObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        mountObservers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.rescan() }
            }
        }
    }

    func items(for id: String) -> [FoundItem] { scan.items(for: id).sorted { ($0.kind.rawValue, $0.path) < ($1.kind.rawValue, $1.path) } }
    func isCurrentBundle(_ i: FoundItem) -> Bool { !FoundMerge.isElsewhere(i, bundle: bundle.root) }

    func useSource(_ i: FoundItem, for id: String) {
        guard bundleOK, selected?.hasProfile == true else { notice = "This bundle has no profile for \(id): use the bundle that has one."; return }
        setOverride(id) { $0.game = (i.path as NSString).abbreviatingWithTildeInPath }
        notice = "Using \((i.path as NSString).abbreviatingWithTildeInPath) as the game for \(id)."
    }
    func installPack(_ i: FoundItem) {
        guard canStart, caps.unpack else { NSSound.beep(); return }
        start(.unpack(i.url), "unpack")
    }
    func playWith(_ bundleItem: FoundItem, _ id: String) { start(.play, id, using: PlayBundle(root: bundleItem.url)) }
    func addBundle(_ i: FoundItem) {
        let path = (i.path as NSString).abbreviatingWithTildeInPath
        if !settings.bundles.contains(where: { $0.path == path }) { settings.bundles.append(BundleRef(path: path)) }
        settings.selectedBundle = path; saveSettings(); selection = nil; refresh()
    }
    /// The explicit copy: size and free space are shown first (the view asks); runs off the main thread.
    func copyIntoBundle(_ i: FoundItem, check: CopyPlan.Check) {
        notice = "Copying \(ScanReport.size(check.size))…"
        let src = i.url
        Task.detached(priority: .utility) {
            let msg: String
            do { try CopyPlan.perform(check, source: src); msg = "Copied into the bundle's games/ folder." }
            catch { msg = "Not copied: \(error.localizedDescription)" }
            await MainActor.run { self.notice = msg; self.refresh() }
        }
    }

    // MARK: navigation

    func move(dx: Int, dy: Int) {
        let v = visibleTitles
        guard !v.isEmpty else { return }
        let i = v.firstIndex { $0.id == selection } ?? 0
        var n = i + dx + dy * max(1, columns)
        n = min(max(0, n), v.count - 1)
        selection = v[n].id
    }

    func playSelected(ask: Bool = false) { if let s = selection { requestPlay(s, forceAsk: ask) } }

    func openLogs(_ id: String?) {
        let fm = FileManager.default
        if let id, fm.fileExists(atPath: LauncherPaths.logs.appendingPathComponent("\(id).log").path) {
            NSWorkspace.shared.activateFileViewerSelecting([LauncherPaths.logs.appendingPathComponent("\(id).log")])
        } else {
            try? fm.createDirectory(at: LauncherPaths.logs, withIntermediateDirectories: true)
            NSWorkspace.shared.open(LauncherPaths.logs)
        }
    }
}

/// The launcher's own log: ~/Library/Logs/NPS5 Launcher/launcher.log (and stderr).
enum Log {
    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        FileHandle.standardError.write(Data(line.utf8))
        let u = LauncherPaths.logs.appendingPathComponent("launcher.log")
        try? FileManager.default.createDirectory(at: LauncherPaths.logs, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: u, atomically: true, encoding: .utf8) }
    }
}
