import SwiftUI
import AppKit
import LauncherCore

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    @FocusState private var gridFocused: Bool
    @StateObject private var doctor = DoctorModel(context: { DoctorContext.live(extraBundles: LauncherSettings.load(from: LauncherPaths.settingsFile).bundles.map(\.url)) })

    var body: some View {
        VStack(spacing: 0) {
                TopBar(model: model)
                if let v = model.compat, !v.ok { CompatBanner(model: model, verdict: v) }
                HStack(spacing: 0) {
                    if model.bundleOK { grid } else { NoBundle(model: model) }
                    if model.showDetail, let t = model.selected {
                        DetailPanel(model: model, title: t)
                            .frame(width: Theme.detailWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                if model.job != nil || model.result != nil {
                    JobBar(model: model).transition(.move(edge: .bottom).combined(with: .opacity))
                }
        }
        // the backdrop is a background: a fill-mode image must never size the layout
        .background { ZStack { Theme.bg; Backdrop(model: model) }.ignoresSafeArea() }
        .animation(.easeOut(duration: 0.25), value: model.job == nil)
        .animation(.easeOut(duration: 0.25), value: model.showDetail)
        .preferredColorScheme(.dark)
        .frame(minWidth: 980, minHeight: 620)
        .sheet(isPresented: $model.showDoctor, onDismiss: { DoctorSeen.mark() }) {
            DoctorView(doctor: doctor, model: model, onClose: { model.showDoctor = false })
        }
        .sheet(item: Binding(get: { model.launchSheet }, set: { if $0 == nil { model.cancelLaunch() } })) { sheet in
            LaunchSheetView(titleName: sheet.titleName, reason: sheet.reason,
                            draft: Binding(get: { model.launchSheet?.draft ?? sheet.draft }, set: { model.launchSheet?.draft = $0 }),
                            onPlay: { model.confirmLaunch() }, onSkip: { model.confirmLaunch(skip: true) }, onCancel: { model.cancelLaunch() })
        }
    }

    private var grid: some View {
        GeometryReader { geo in
            let cols = max(1, Int((geo.size.width - 2 * Theme.margin + Theme.gridSpacing) / (Theme.tileWidth + Theme.gridSpacing)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(Theme.tileWidth), spacing: Theme.gridSpacing), count: cols), spacing: Theme.gridSpacing + 8) {
                        ForEach(model.visibleTitles) { t in
                            CoverTile(model: model, title: t, selected: model.selection == t.id)
                                .id(t.id)
                                .onTapGesture(count: 2) { model.selection = t.id; model.requestPlay(t.id, forceAsk: NSEvent.modifierFlags.contains(.option)) }
                                .simultaneousGesture(TapGesture().onEnded { model.selection = t.id; gridFocused = true })
                                .contextMenu { TitleMenu(model: model, title: t) }
                        }
                    }
                    .padding(Theme.margin)
                    if model.visibleTitles.isEmpty && !model.loading {
                        Text(model.search.isEmpty ? "No games to show. Put a .pkg or dump folder into the bundle's games/ folder." : "No game matches “\(model.search)”.")
                            .foregroundStyle(Theme.text2).padding(40)
                    }
                }
                .scrollIndicators(.automatic)
                .onChange(of: model.selection) { _, s in
                    guard let s else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(s, anchor: .center) }
                }
            }
            .onAppear { model.columns = cols }
            .onChange(of: cols) { _, c in model.columns = c }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .onAppear { gridFocused = true }
        .onKeyPress(.leftArrow) { model.move(dx: -1, dy: 0); return .handled }
        .onKeyPress(.rightArrow) { model.move(dx: 1, dy: 0); return .handled }
        .onKeyPress(.upArrow) { model.move(dx: 0, dy: -1); return .handled }
        .onKeyPress(.downArrow) { model.move(dx: 0, dy: 1); return .handled }
        .onKeyPress(.return) { model.playSelected(); return .handled }
        .onKeyPress(.space) { model.showDetail.toggle(); return .handled }
    }
}

/// The selected game's landscape key art, blurred behind everything.
struct Backdrop: View {
    @ObservedObject var model: LibraryModel
    var body: some View {
        ZStack {
            if let id = model.selection, let img = model.backdrop(id) {
                let wide = model.artFor(id).backdrop != nil   // real key art; a square icon only as a faint glow
                Color.clear.overlay {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                        .blur(radius: wide ? 50 : 90).opacity(wide ? 0.38 : 0.22)
                }
                .clipped()
                .id(id).transition(.opacity)
            }
            LinearGradient(colors: [Theme.bg.opacity(0.2), Theme.bg.opacity(0.92)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .animation(.easeInOut(duration: 0.35), value: model.selection)
        .allowsHitTesting(false)
    }
}

struct TopBar: View {
    @ObservedObject var model: LibraryModel
    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage()).resizable().frame(width: 30, height: 30)
                Text("Library").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(Theme.text)
                if model.loading { ProgressView().controlSize(.small) }
            }
            Menu {
                ForEach(model.settings.bundles) { b in
                    Button { model.settings.selectedBundle = b.path; model.saveSettings(); model.selection = nil; model.refresh() } label: {
                        if b == model.bundleRef { Label(b.displayName, systemImage: "checkmark") } else { Text(b.displayName) }
                    }
                }
                let others = model.scan.items(.bundle).filter { b in !model.settings.bundles.contains { $0.url.path == b.path } && b.offline != true }
                if !others.isEmpty {
                    Divider()
                    Text("Found on this Mac and your drives")
                    ForEach(others) { b in Button("\(b.version ?? (b.path as NSString).lastPathComponent)  ·  \(b.place)") { model.addBundle(b) } }
                }
                Divider()
                Button("Add a bundle…") { BundlePicker.add(model) }
                if model.caps.unpack { Button("Install a pack…") { BundlePicker.unpack(model) } }
                Button("Show bundle in Finder") { NSWorkspace.shared.open(model.bundle.root) }
            } label: {
                Label(model.bundleRef.displayName, systemImage: "shippingbox")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .foregroundStyle(Theme.text2)
            Spacer()
            Picker("", selection: $model.filter) {
                ForEach(LibraryFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 290)
            TextField("Search", text: $model.search).textFieldStyle(.roundedBorder).frame(width: 180)
            Button { model.refresh(); model.rescan() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).help("Refresh and search for builds again (⌘R)")
            if model.scanning { ProgressView().controlSize(.small).help("Searching for builds: \(model.scanProgress)") }
            Button { model.showDetail.toggle() } label: { Image(systemName: "sidebar.right") }.buttonStyle(.borderless).help("Details (Space)")
            Button { model.showDoctor = true } label: { Image(systemName: "stethoscope") }.buttonStyle(.borderless).help("Check my Mac: is everything nativeps5 needs here?")
            SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.borderless).help("Settings (⌘,)")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 24).padding(.vertical, 12)
        .frame(height: 60)
        .background(Theme.bg.opacity(0.55))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

/// A bundle outside the range this launcher declares: said plainly, above the games.
struct CompatBanner: View {
    @ObservedObject var model: LibraryModel
    let verdict: CompatVerdict
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.first)
            Text(Compat.current.message(verdict)).font(.system(size: 13)).foregroundStyle(Theme.text)
            Spacer()
            Button("Check my Mac") { model.showDoctor = true }.controlSize(.small)
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
        .background(Theme.first.opacity(0.15))
    }
}

/// First start: the doctor opens by itself once (a marker file remembers it).
enum DoctorSeen {
    static var url: URL { LauncherPaths.support.appendingPathComponent("doctor-seen") }
    static var seen: Bool { FileManager.default.fileExists(atPath: url.path) }
    static func mark() { try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try? "1\n".write(to: url, atomically: true, encoding: .utf8) }
}

struct NoBundle: View {
    @ObservedObject var model: LibraryModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "shippingbox").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.text2)
            Text("No nativeps5 bundle at \(model.bundleRef.displayName)").font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
            Text("The setup script installs it at ~/nativeps5-v2.0. Choose the folder that holds ./play.").foregroundStyle(Theme.text2)
            Button("Choose bundle folder…") { BundlePicker.add(model) }.controlSize(.large).keyboardShortcut(.defaultAction)
            Button("Check my Mac") { model.showDoctor = true }.controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TitleMenu: View {
    @ObservedObject var model: LibraryModel
    let title: Title
    var body: some View {
        Button("Play") { model.requestPlay(title.id) }.disabled(!model.canStart || !title.playable)
        Button("Build only") { model.start(.buildOnly, title.id) }.disabled(!model.canStart || !title.playable)
        Button("Prepare shaders") { model.start(.prepareOnly, title.id) }.disabled(!model.canStart || !title.playable)
        if model.caps.pack { Button("Pack for another Mac") { model.start(.pack, title.id) }.disabled(!model.canStart || !title.built) }
        Button("Export save") { model.start(.exportSave, title.id) }.disabled(!model.canStart || !title.hasSave)
        Divider()
        Button("Open log") { model.openLogs(title.id) }
        Button(model.isHidden(title.id) ? "Unhide" : "Hide from library") { model.setHidden(title.id, !model.isHidden(title.id)) }
    }
}

enum BundlePicker {
    @MainActor static func add(_ model: LibraryModel) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = "Use This Bundle"; p.message = "The nativeps5 bundle folder (it holds ./play)"
        p.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard p.runModal() == .OK, let u = p.url else { return }
        let path = (u.path as NSString).abbreviatingWithTildeInPath
        if !model.settings.bundles.contains(where: { $0.path == path }) {
            // the default entry that was never there is replaced rather than kept as a dead row
            if model.settings.bundles.count == 1, !model.bundleOK, model.settings.bundles[0].path == LauncherSettings.defaultBundlePath {
                model.settings.bundles = []
            }
            model.settings.bundles.append(BundleRef(path: path))
        }
        model.settings.selectedBundle = path
        model.saveSettings(); model.selection = nil; model.refresh()
    }
    @MainActor static func unpack(_ model: LibraryModel) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.zip]; p.prompt = "Install"; p.message = "A pack made with ./play --pack on another Mac"
        guard p.runModal() == .OK, let u = p.url else { return }
        model.start(.unpack(u), "unpack")
    }
}
