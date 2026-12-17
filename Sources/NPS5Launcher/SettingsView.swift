import SwiftUI
import AppKit
import LauncherCore

struct SettingsView: View {
    @ObservedObject var model: LibraryModel
    @State private var pick: BundleRef.ID?

    var body: some View {
        Form {
            Section {
                List(selection: $pick) {
                    ForEach(model.settings.bundles) { b in
                        HStack {
                            Image(systemName: PlayBundle(root: b.url).exists ? "shippingbox.fill" : "exclamationmark.triangle")
                                .foregroundStyle(PlayBundle(root: b.url).exists ? Theme.accent : Theme.first)
                            VStack(alignment: .leading) {
                                TextField("Label", text: label(b), prompt: Text((b.path as NSString).lastPathComponent))
                                    .textFieldStyle(.plain)
                                Text(b.path).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if b == model.bundleRef { Text("shown").font(.caption).foregroundStyle(.secondary) }
                        }
                        .tag(b.id)
                    }
                }
                .frame(minHeight: 110)
                HStack {
                    Button("Add…") { BundlePicker.add(model) }
                    Button("Remove") {
                        model.settings.bundles.removeAll { $0.id == pick }
                        if model.settings.bundles.isEmpty { model.settings.bundles = [BundleRef(path: LauncherSettings.defaultBundlePath)] }
                        model.saveSettings(); model.refresh()
                    }
                    .disabled(pick == nil)
                    Button("Show") { model.settings.selectedBundle = pick; model.saveSettings(); model.selection = nil; model.refresh() }.disabled(pick == nil)
                }
            } header: { Text("Bundles") } footer: {
                Text("Folders that hold ./play: the one the setup script installs (~/nativeps5-v2.0), another disk, or a bundle copied for another Mac.")
            }
            Section {
                Toggle("Show homebrew / test titles", isOn: Binding(get: { model.settings.showHomebrew }, set: { model.settings.showHomebrew = $0; model.saveSettings(); model.refresh(); model.rescan() }))
            } footer: { Text("Test programs and developer demos (for example ids starting PPSA99, or anything in a testbed folder) are hidden from the library and the search by default.") }
            Section {
                Toggle("Show hidden games", isOn: Binding(get: { model.settings.showHidden }, set: { model.settings.showHidden = $0; model.saveSettings(); model.refresh(); model.rescan() }))
                if model.settings.hiddenTitles.isEmpty && model.settings.hiddenPaths.isEmpty {
                    Text("Nothing hidden. Use \"Hide from library\" on a game (right-click or the detail panel).").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.settings.hiddenTitles, id: \.self) { id in
                    HStack {
                        Text(model.titles.first { $0.id == id }?.name ?? id)
                        Text(id).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Unhide") { model.setHidden(id, false) }
                    }
                }
                ForEach(model.settings.hiddenPaths, id: \.self) { p in
                    HStack {
                        Text((p as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Unhide") { model.unhidePath(p) }
                    }
                }
            } header: { Text("Hidden games") } footer: {
                Text("Hidden games are left out of the library, the search results and \"Found elsewhere\". Nothing is deleted; this list is only in your settings file.")
            }
            Section {
                ForEach(model.scanRoots, id: \.path) { r in
                    Toggle(isOn: Binding(get: { r.enabled }, set: { set($0, r) })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.label ?? (r.path as NSString).abbreviatingWithTildeInPath)
                            Text(r.origin == .user ? "added by you" : r.origin == .bundle ? "a bundle in your list" : "automatic").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Button("Add folder…") { addLocation() }
                    Button("Remove added") { removeUserLocations() }.disabled(model.settings.searchLocations.isEmpty)
                    Spacer()
                    if model.scanning { ProgressView().controlSize(.small); Text(model.scanProgress).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Button("Rescan") { model.rescan() }.disabled(model.scanning)
                    Button("Full rescan") { model.rescan(full: true) }.disabled(model.scanning).help("Ignore the cache and read everything again")
                }
            } header: { Text("Search locations") } footer: {
                Text("Where the launcher looks for older builds, packs and game files: Spotlight first, then these folders (4 levels deep). Every mounted drive is searched when it connects. Nothing found is changed or deleted.")
            }
            Section("Library") {
                Toggle("Show games that are not installed", isOn: Binding(get: { model.settings.showMissing }, set: { model.settings.showMissing = $0; model.saveSettings() }))
            }
            Section {
                LabeledContent("Settings file") { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([LauncherPaths.settingsFile]) } }
                LabeledContent("Cover art cache") {
                    Button("Clear") { try? FileManager.default.removeItem(at: LauncherPaths.artCache); model.refresh() }
                }
                LabeledContent("Logs") { Button("Open") { model.openLogs(nil) } }
            } footer: {
                Text("Cover art comes from your own game files at run time and is kept only in this Mac's cache.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 680)
    }

    private func set(_ on: Bool, _ r: ScanRoot) {
        if r.origin == .user {
            if let i = model.settings.searchLocations.firstIndex(where: { $0.path == r.path }) { model.settings.searchLocations[i].enabled = on ? nil : false }
        } else {
            model.settings.searchOff.removeAll { $0 == r.path }
            if !on { model.settings.searchOff.append(r.path) }
        }
        model.saveSettings(); model.rescan()
    }
    private func addLocation() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true; p.prompt = "Search This Folder"
        guard p.runModal() == .OK else { return }
        for u in p.urls where !model.settings.searchLocations.contains(where: { $0.path == u.path }) { model.settings.searchLocations.append(SearchLocation(path: u.path)) }
        model.saveSettings(); model.rescan()
    }
    private func removeUserLocations() { model.settings.searchLocations = []; model.saveSettings(); model.rescan() }

    private func label(_ b: BundleRef) -> Binding<String> {
        Binding(get: { b.label ?? "" }, set: { v in
            if let i = model.settings.bundles.firstIndex(of: b) { model.settings.bundles[i].label = v.isEmpty ? nil : v; model.saveSettings() }
        })
    }
}
