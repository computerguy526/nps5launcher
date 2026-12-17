import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LauncherCore

struct DetailPanel: View {
    @ObservedObject var model: LibraryModel
    let title: Title

    @State private var longPressed = false
    private var running: Bool { model.job?.titleID == title.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                VStack(alignment: .leading, spacing: 8) {
                    Text(title.name).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.text).lineLimit(3)
                    HStack(spacing: 8) {
                        Text(title.id).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text2)
                        if let j = model.job, running { Chip(text: j.parser.phase.label, color: Theme.color(j.parser.phase), pulsing: true) }
                        else { Chip(text: title.chipLabel, color: Theme.color(title.state)) }
                    }
                    facts
                }
                playButton
                macApp
                actions
                Divider().overlay(Theme.line)
                BuildsSection(model: model, title: title)
                DisplaySection(model: model, title: title)
                location
                if model.caps.dlc { dlc }
            }
            .padding(22)
        }
        .background(Theme.surface.opacity(0.82))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
    }

    private var hero: some View {
        Color.clear.overlay {
            if let img = model.backdrop(title.id) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                PlaceholderCover(id: title.id, name: "")
            }
        }
        .frame(height: 170).frame(maxWidth: .infinity).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if model.front(title.id) != nil, model.artFor(title.id).backdrop != nil {   // the small box only beside real key art
                CoverArt(model: model, title: title).frame(width: 74, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
                    .shadow(radius: 8).padding(12)
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 5) {
            fact("clock", title.lastPlayed.map { "Last played " + $0.formatted(.relative(presentation: .named)) } ?? "Not played yet")
            fact("externaldrive", title.hasSave ? "Save on this Mac" : (title.bundleSave ? "The bundle carries a save (installed at the first start)" : "No save yet"))
            switch title.state {
            case .needsFirstStart: fact("hourglass", "The first start translates the game on this Mac: 15-40 minutes, then shaders 10-20 minutes.")
            case .needsShaders: fact("cpu", "Built. The shader cache is prepared at the next start (10-20 minutes).")
            case .foundElsewhere: fact("externaldrive.badge.checkmark", "Not in this bundle, but found on \(title.foundVolume ?? "this Mac"): see Builds & sources below to use it or install it.")
            case .notInstalled: fact("questionmark.folder", "No game found. Put its .pkg or dump folder into the bundle's games/ folder, or choose it below.")
            case .ready: EmptyView()
            }
        }
        .font(.system(size: 12.5)).foregroundStyle(Theme.text2)
    }
    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: icon).frame(width: 14)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var playButton: some View {
        if running {
            Button(role: .destructive) { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                .buttonStyle(BigButtonStyle(color: Theme.danger))
        } else {
            Button { model.start(.play, title.id) } label: {
                Label(title.state == .needsFirstStart ? "First start" : "Play", systemImage: "play.fill")
            }
            .buttonStyle(BigButtonStyle(color: Theme.accent))
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in longPressed = true })
            .disabled(!model.canStart || !title.playable)
            .help(model.busyPID.map { "Another ./play is running (pid \($0))" } ?? "Play (Return, or A / Cross on a controller). Option-click or hold to choose the display again.")
        }
    }

    /// "Make Mac app" next to Play's row: a normal Mac app of this game; "Rebuild app" when the bundle's runtime or the game's profile moved on.
    @ViewBuilder private var macApp: some View {
        let made = model.madeApp(title.id)
        let exists = made != nil && !model.appMissing.contains(title.id)
        let stale = exists && (model.appState[title.id]?.needsRebuild ?? false)
        let why = AppMaker.disabledReason(built: title.built, shaders: title.shaders, hasGame: title.gameLocation != nil,
                                          hasEngine: FileManager.default.fileExists(atPath: AppMaker.engineURL(model.bundle).path), busy: !model.canStart)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { model.makeApp(title.id) } label: {
                    Label(stale ? "Rebuild app" : (exists ? "Make Mac app again" : "Make Mac app"), systemImage: "app.badge")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large).disabled(why != nil)
                .help(why ?? "Make this game a normal Mac app (about a minute). It points at your game files; nothing of the game is copied into it.")
                if exists, let m = made {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: m.path)]) } label: { Label("Show in Finder", systemImage: "folder") }
                        .buttonStyle(.bordered).controlSize(.large)
                    Button { model.addToDock(URL(fileURLWithPath: m.path)) } label: { Label("Add to Dock", systemImage: "dock.rectangle") }
                        .buttonStyle(.bordered).controlSize(.large)
                }
            }
            if let why { Text(why).font(.caption).foregroundStyle(Theme.text2) }
            else if let m = made, !exists { Text("The app was moved or deleted (\((m.path as NSString).abbreviatingWithTildeInPath)). Make it again.").font(.caption).foregroundStyle(Theme.first) }
            else if stale { Text("This Mac app was made from an older nativeps5 (\(model.appState[title.id]?.reasons.joined(separator: ", ") ?? "")). Press Rebuild app.").font(.caption).foregroundStyle(Theme.first) }
            if let h = model.dockHint { Text(h).font(.caption).foregroundStyle(Theme.text2) }
        }
    }

    private var actions: some View {
        let can = model.canStart && title.playable
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            action("Build only", "hammer", can) { model.start(.buildOnly, title.id) }
            action("Prepare shaders", "cpu", can) { model.start(.prepareOnly, title.id) }
            if model.caps.pack { action("Pack", "archivebox", model.canStart && title.built) { model.start(.pack, title.id) } }
            if model.caps.exportSave { action("Export save", "square.and.arrow.up", model.canStart && title.hasSave) { model.start(.exportSave, title.id) } }
            action("Open log", "doc.text.magnifyingglass", true) { model.openLogs(title.id) }
            action("Choose cover…", "photo", true) { chooseCover() }
            if model.hasFrames(title.id) { action("Cover from play", "film", true) { model.useFrameCover(title.id) } }
            if model.override(title.id).cover != nil { action("Game's own cover", "arrow.uturn.backward", true) { model.setOverride(title.id) { $0.cover = nil } } }
            action(model.isHidden(title.id) ? "Unhide" : "Hide from library", model.isHidden(title.id) ? "eye" : "eye.slash", true) { model.setHidden(title.id, !model.isHidden(title.id)) }
        }
    }
    private func action(_ label: String, _ icon: String, _ enabled: Bool, _ run: @escaping () -> Void) -> some View {
        // fixed icon column (same width + centre for every symbol) so icons and titles line up across rows and columns
        Button(action: run) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 20, height: 18, alignment: .center)
                Text(label)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.leading, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered).controlSize(.regular).disabled(!enabled)
    }

    private var location: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("GAME LOCATION").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.text2)
            Text(title.gameLocation.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Not found")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(2).truncationMode(.head)
                .textSelection(.enabled)
            if title.onDrive { Text("On the transfer drive (games/dump-location.txt)").font(.caption).foregroundStyle(Theme.text2) }
            HStack {
                Button("Choose…") { chooseGame() }
                if title.gameFromOverride { Button("Use games/ folder") { model.setOverride(title.id) { $0.game = nil } } }
                if let g = title.gameLocation { Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([g]) } }
            }
            .controlSize(.small)
        }
    }

    private var dlc: some View {
        let o = model.override(title.id)
        return Toggle(isOn: Binding(get: { o.dlc != "off" }, set: { on in model.setOverride(title.id) { $0.dlc = on ? nil : "off" } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add-ons (DLC)").foregroundStyle(Theme.text)
                Text("From the DLC folder beside the game. A change translates the game again at the next start.").font(.caption).foregroundStyle(Theme.text2)
            }
        }
        .toggleStyle(.switch).disabled(model.job != nil)
    }

    private func chooseGame() {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = true; p.allowsMultipleSelection = false
        p.prompt = "Use"; p.message = "The game's .pkg, or its dump folder (the one that holds eboot.bin)"
        guard p.runModal() == .OK, let u = p.url else { return }
        model.setOverride(title.id) { $0.game = (u.path as NSString).abbreviatingWithTildeInPath }
    }
    private func chooseCover() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.prompt = "Use as Cover"
        guard p.runModal() == .OK, let u = p.url else { return }
        model.setOverride(title.id) { $0.cover = u.path }
    }
}

struct JobBar: View {
    @ObservedObject var model: LibraryModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let j = model.job {
                HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(j.titleName) · \(j.parser.summary(now: model.tick))").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(j.parser.lastLine.isEmpty ? CommandBuilder.shellLine([j.action.label]) : j.parser.lastLine)
                            .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.text2).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if let f = j.parser.fraction {
                        ProgressView(value: f).frame(width: 180).tint(Theme.color(j.parser.phase))
                        Text("\(Int(f * 100)) %").monospacedDigit().foregroundStyle(Theme.text2)
                    }
                    Text(Self.elapsed(since: j.process.started, now: model.tick)).monospacedDigit().foregroundStyle(Theme.text2)
                    Button("Open log") { model.openLogs(j.titleID) }
                    Button(role: .destructive) { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                        .keyboardShortcut(".", modifiers: .command).tint(Theme.danger)
                }
                if j.action.startsGame {
                    Label(Notices.warmUp, systemImage: "info.circle")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.first)
                }
            } else if let r = model.result {
                HStack(spacing: 12) {
                    Image(systemName: PlayExit.isFailure(r.code) ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(PlayExit.isFailure(r.code) ? Theme.danger : Theme.ready)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(r.titleName) · \(r.message)").foregroundStyle(Theme.text).lineLimit(3)
                        ForEach(r.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(Theme.text2) }
                        if r.appPath != nil, let h = model.dockHint { Text(h).font(.caption).foregroundStyle(Theme.text2) }
                    }
                    Spacer()
                    if let a = r.appPath {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([a]) }
                        Button("Add to Dock") { model.addToDock(a) }
                    }
                    Button("Open log") { NSWorkspace.shared.activateFileViewerSelecting([r.log]) }
                    Button { model.result = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .font(.system(size: 13))
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .background(Theme.surface.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
    static func elapsed(since: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(since)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The big console-style primary button: a solid accent capsule that brightens on hover and sinks when pressed.
struct BigButtonStyle: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(enabled ? color.opacity(hover ? 1 : 0.9) : Theme.surfaceHi))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.15), lineWidth: 1))
            .shadow(color: enabled ? color.opacity(hover ? 0.55 : 0.35) : .clear, radius: hover ? 16 : 10, y: 4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(enabled ? 1 : 0.5)
            .animation(Theme.hover, value: hover)
            .onHover { hover = $0 }
            .contentShape(Rectangle())
    }
}
