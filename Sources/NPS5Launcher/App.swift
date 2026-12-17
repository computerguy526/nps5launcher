import SwiftUI
import AppKit
import LauncherCore

// Command-line modes (no window, used by scripts/make_app.sh and to check the look without screen capture):
//   NPS5Launcher --render-icon DIR                         the AppIcon.iconset PNGs
//   NPS5Launcher --snapshot OUT.png --bundle DIR [--select ID] [--size 1440x900]   the library view with that bundle, rendered offscreen
//   NPS5Launcher --snapshot-sheet OUT.png [--single] [--fullscreen]   the Play sheet (display / full screen / window), offscreen
//   NPS5Launcher --run ID [--action build|prepare|play|pack|export] [--bundle DIR] [--stop-after S]   one job through the same code as the buttons, headless
//   NPS5Launcher --scan [--json] [--root DIR ...] [--no-spotlight] [--budget S] [--cache FILE] [--homebrew] [--show-hidden]   read-only search for bundles, built apps, packs, sources
//   nps5launcher --doctor [--json] [--bundle DIR ...]       Check my Mac as text / JSON (exit 0 = ready); --compat prints the compat record
//   nps5launcher --snapshot-doctor OUT.png [--bundle DIR]   the Check my Mac window, offscreen
//   NPS5Launcher --list --bundle DIR                       discovery as text (one line per title)
enum CLI {
    static func run() -> Bool {
        let a = CommandLine.arguments
        func value(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let dir = value("--render-icon") {
            NSApplication.shared.setActivationPolicy(.prohibited)
            do { try MainActor.assumeIsolated { try Render.iconset(to: URL(fileURLWithPath: dir)) } }
            catch { fputs("render-icon: \(error)\n", stderr); exit(1) }
            exit(0)
        }
        if a.contains("--compat") { print(Compat.current.json); exit(0) }
        if a.contains("--doctor") {   // headless "Check my Mac"; --bundle DIR (repeatable) adds candidates; exit 0 = ready, 1 = something to fix
            let extra = a.indices.filter { a[$0] == "--bundle" && $0 + 1 < a.count }.map { URL(fileURLWithPath: a[$0 + 1]) }
            let r = Doctor.check(.live(extraBundles: extra))
            print(a.contains("--json") ? r.json : r.text)
            exit(r.ready ? 0 : 1)
        }
        if let out = value("--snapshot-doctor") {   // the Check my Mac window as the real environment sees it, offscreen
            NSApplication.shared.setActivationPolicy(.prohibited)
            let extra = a.indices.filter { a[$0] == "--bundle" && $0 + 1 < a.count }.map { URL(fileURLWithPath: a[$0 + 1]) }
            MainActor.assumeIsolated {
                let d = DoctorModel(context: { .live(extraBundles: extra) })
                d.report = Doctor.check(.live(extraBundles: extra))
                do { try Render.window(DoctorView(doctor: d, model: nil, onClose: {}), size: CGSize(width: 640, height: 760), to: URL(fileURLWithPath: out)); print("snapshot: \(out)") }
                catch { fputs("snapshot: \(error)\n", stderr); exit(1) }
            }
            exit(0)
        }
        if a.contains("--run") {
            guard let req = RunRequest.parse(a) else { fputs("usage: --run ID [--action build|prepare|play|pack|export] [--bundle DIR] [--stop-after SECONDS]\n", stderr); exit(2) }
            NSApplication.shared.setActivationPolicy(.prohibited)
            let code = MainActor.assumeIsolated { HeadlessRun.run(req) }
            exit(code)
        }
        if a.contains("--scan") {   // read-only discovery of bundles / apps / packs / sources on this Mac and its drives
            let roots = a.indices.filter { a[$0] == "--root" && $0 + 1 < a.count }.map { a[$0 + 1] }
            var o = ScanOptions(); if a.contains("--no-spotlight") { o.useSpotlight = false }
            if let b = value("--budget"), let d = Double(b) { o.rootBudget = d }
            let s = LauncherSettings.load(from: LauncherPaths.settingsFile)
            let list = roots.isEmpty ? ScanRoots.automatic(extra: s.bundles.map { $0.url.path }, user: s.searchLocations.map(\.root), off: Set(s.searchOff))
                                     : roots.map { ScanRoot(path: $0, origin: .user) }
            let cacheURL = value("--cache").map { URL(fileURLWithPath: $0) }
            var r = BuildScanner(options: o).scan(roots: list, cache: cacheURL.flatMap(ScanStore.load)?.items ?? [])
            if !a.contains("--homebrew") && !s.showHomebrew { r = HomebrewFilter.filter(r) }
            if let c = cacheURL { ScanStore.save(r, to: c) }   // the cache keeps the hidden items (hiding is a view rule); only the output is filtered
            if !a.contains("--show-hidden") && !s.showHidden { r = s.hiddenRules.filter(r) }
            if a.contains("--json") { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; print(String(decoding: (try? e.encode(r)) ?? Data(), as: UTF8.self)) }
            else { print(ScanReport.text(r)) }
            exit(0)
        }
        if a.contains("--list"), let b = value("--bundle") {
            let bundle = PlayBundle(root: URL(fileURLWithPath: b))
            guard bundle.exists else { fputs("no ./play bundle at \(b)\n", stderr); exit(4) }
            for t in bundle.titles() {
                let art = ArtLocator.resolve(bundle: bundle, title: t)
                print("\(t.id)\t\(t.state.label)\t\(t.name)\tgame=\(t.gameLocation?.path ?? "-")\tsave=\(t.hasSave ? "yes" : "no")\tart=\(art.sources.isEmpty ? "placeholder" : art.sources.joined(separator: ", "))")
            }
            print("pack: \(PlayCapabilities(helpText: LibraryModel.helpText(bundle)).pack ? "yes" : "no")")
            exit(0)
        }
        if let out = value("--snapshot-sheet") {   // the Play sheet with two made-up displays (--single: one), offscreen
            NSApplication.shared.setActivationPolicy(.prohibited)
            MainActor.assumeIsolated {
                let ds = [DisplayInfo(id: 1, uuid: "A", name: "Built-in Liquid Retina XDR", isBuiltin: true, isMain: true, width: 1728, height: 1117, index: 0),
                          DisplayInfo(id: 2, uuid: "B", name: "DELL U2723QE", isBuiltin: false, isMain: false, width: 3840, height: 2160, index: 1)]
                var d = LaunchDraft(displays: a.contains("--single") ? [ds[0]] : ds, start: nil)
                if a.contains("--fullscreen") { d.mode = .fullscreen }
                struct Host: View {
                    @State var d: LaunchDraft
                    var body: some View {
                        ZStack { Theme.bg; LaunchSheetView(titleName: "God of War Sons of Sparta", reason: .first, draft: $d, onPlay: {}, onSkip: {}, onCancel: {}).shadow(radius: 20) }
                    }
                }
                let w = d.multiple ? 640.0 : 560.0
                do { try Render.window(Host(d: d), size: CGSize(width: w, height: d.mode == .window ? 540 : 500), to: URL(fileURLWithPath: out)); print("snapshot: \(out)") }
                catch { fputs("snapshot: \(error)\n", stderr); exit(1) }
            }
            exit(0)
        }
        if let out = value("--snapshot"), let b = value("--bundle") {
            NSApplication.shared.setActivationPolicy(.prohibited)
            MainActor.assumeIsolated {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-snapshot-settings.json")
                var s = LauncherSettings(); s.bundles = [BundleRef(path: b)]
                try? s.save(to: tmp)
                let m = LibraryModel(settingsURL: tmp, persist: false, scanCache: tmp.deletingLastPathComponent().appendingPathComponent("nps5-snapshot-scan-none.json"))
                m.refreshNow()
                if a.contains("--with-scan") {   // a real read-only scan, merged into the view
                    let r = BuildScanner().scan(roots: m.scanRoots)
                    m.applyScan(r)
                    m.resolveFoundArtNow()
                }
                if a.contains("--filter-elsewhere") { m.filter = .elsewhere }
                if let sel = value("--select") { m.selection = sel }
                let dims = (value("--size") ?? "1440x900").split(separator: "x").compactMap { Double($0) }
                let size = CGSize(width: dims.first ?? 1440, height: dims.count > 1 ? dims[1] : 900)
                do { try Render.window(LibraryView(model: m), size: size, to: URL(fileURLWithPath: out)); print("snapshot: \(out)") }
                catch { fputs("snapshot: \(error)\n", stderr); exit(1) }
                try? FileManager.default.removeItem(at: tmp)
            }
            exit(0)
        }
        return false
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: LibraryModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let m = model, let j = m.job else { return .terminateNow }
            let a = NSAlert()
            a.messageText = "\(j.action.label) of \(j.titleName) is running"
            a.informativeText = "Quitting stops it. Nothing is lost: the next start continues where it stopped."
            a.addButton(withTitle: "Stop and Quit"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            j.process.stop(grace: 8)
            let until = Date().addingTimeInterval(9)
            while j.process.running && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            return .terminateNow
        }
    }
}

@main
struct NPS5LauncherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model: LibraryModel
    @State private var pad: Gamepad?

    init() {
        if CLI.run() { exit(0) }
        _model = StateObject(wrappedValue: LibraryModel())
    }

    var body: some Scene {
        Window("NPS5 Launcher", id: "library") {
            LibraryView(model: model)
                .onAppear {
                    delegate.model = model
                    Log.write("launcher started; settings \(LauncherPaths.settingsFile.path)")
                    model.refresh()
                    if !DoctorSeen.seen { model.showDoctor = true }
                    model.rescan()
                    model.watchVolumes()
                    if pad == nil { pad = Gamepad(model: model) }
                }
        }
        .defaultSize(width: 1320, height: 840)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("About nps5launcher") { AboutInfo.show() } }
            CommandGroup(after: .help) { Button("Check my Mac") { model.showDoctor = true } }
            CommandGroup(after: .toolbar) {
                Button("Refresh Library") { model.refresh() }.keyboardShortcut("r", modifiers: .command)
                Button("Show Details") { model.showDetail.toggle() }.keyboardShortcut("i", modifiers: .command)
            }
            CommandMenu("Game") {
                Button("Play") { model.playSelected() }.keyboardShortcut(.return, modifiers: .command).disabled(!model.canStart)
                Button("Stop") { model.stop() }.disabled(model.job == nil)
                Divider()
                Button("Open Log") { model.openLogs(model.selection) }.keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
        Settings { SettingsView(model: model) }
    }
}

/// The --run mode: LibraryModel.start / stop (the buttons' own path), the run loop spinning, progress and the result as text. Exit code = play's.
@MainActor
enum HeadlessRun {
    static func run(_ req: RunRequest) -> Int32 {
        var settingsURL = LauncherPaths.settingsFile
        if let b = req.bundle {   // a throw-away settings file: the user's own settings are neither read nor changed
            settingsURL = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-run-\(getpid()).json")
            var s = LauncherSettings(); s.bundles = [BundleRef(path: b)]
            try? s.save(to: settingsURL)
        }
        defer { if req.bundle != nil { try? FileManager.default.removeItem(at: settingsURL) } }
        let m = LibraryModel(settingsURL: settingsURL, persist: false)
        m.refreshNow()
        guard m.bundleOK else { fputs("run: no ./play bundle at \(m.bundle.root.path)\n", stderr); return 4 }
        m.start(req.action, req.titleID)
        guard m.job != nil else {
            if let r = m.result { print("run: \(r.message)"); return 1 }
            fputs("run: cannot start (another job or a ./play is already running)\n", stderr); return 6
        }
        if req.action.startsGame { print("notice: \(Notices.warmUp)") }
        let t0 = Date(); var lastSummary = ""; var stopped = false
        while m.job != nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            if let j = m.job {
                let s = j.parser.summary()
                if s != lastSummary { lastSummary = s; print(String(format: "[%5.0fs] %@", Date().timeIntervalSince(t0), s)); fflush(stdout) }
            }
            if let sa = req.stopAfter, !stopped, Date().timeIntervalSince(t0) >= sa {
                stopped = true; print("[stop] \(sa)s reached: Stop (SIGTERM to the group)"); m.stop()
            }
        }
        guard let r = m.result else { return 1 }
        print(String(format: "result: exit %d after %.0fs: %@", r.code, Date().timeIntervalSince(t0), r.message))
        print("log: \(r.log.path)")
        return r.code
    }
}
