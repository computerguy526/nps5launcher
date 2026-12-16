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
        .frame(width: 560, height: 520)
    }

    private func label(_ b: BundleRef) -> Binding<String> {
        Binding(get: { b.label ?? "" }, set: { v in
            if let i = model.settings.bundles.firstIndex(of: b) { model.settings.bundles[i].label = v.isEmpty ? nil : v; model.saveSettings() }
        })
    }
}
