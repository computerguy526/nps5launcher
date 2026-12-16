import SwiftUI
import AppKit
import LauncherCore

// Command-line modes (no window, used by scripts/make_app.sh and to check the look without screen capture):
//   NPS5Launcher --render-icon DIR                         the AppIcon.iconset PNGs
//   NPS5Launcher --snapshot OUT.png --bundle DIR [--select ID] [--size 1440x900]   the library view with that bundle, rendered offscreen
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
        if let out = value("--snapshot"), let b = value("--bundle") {
            NSApplication.shared.setActivationPolicy(.prohibited)
            MainActor.assumeIsolated {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nps5-launcher-snapshot-settings.json")
                var s = LauncherSettings(); s.bundles = [BundleRef(path: b)]
                try? s.save(to: tmp)
                let m = LibraryModel(settingsURL: tmp, persist: false)
                m.refreshNow()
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
                    if pad == nil { pad = Gamepad(model: model) }
                }
        }
        .defaultSize(width: 1320, height: 840)
        .windowStyle(.hiddenTitleBar)
        .commands {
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
