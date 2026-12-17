import SwiftUI
import AppKit
import LauncherCore

/// "Builds & sources": every bundle-built app, pack and game source the scan found for this game, with what can be done with each.
struct BuildsSection: View {
    @ObservedObject var model: LibraryModel
    let title: Title

    var body: some View {
        let items = model.items(for: title.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("BUILDS & SOURCES").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.text2)
                Spacer()
                if model.scanning { ProgressView().controlSize(.small); Text(model.scanProgress).font(.caption).foregroundStyle(Theme.text2).lineLimit(1) }
                else { Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }.controlSize(.small).help("Search this Mac and its drives again") }
            }
            if items.isEmpty {
                Text(model.scanning ? "Searching…" : "Nothing found for this game outside the bundle's own folders.").font(.caption).foregroundStyle(Theme.text2)
            }
            ForEach(items) { i in ItemRow(model: model, title: title, item: i) }
            if let n = model.notice { Text(n).font(.caption).foregroundStyle(Theme.first).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var model: LibraryModel
    let title: Title
    let item: FoundItem

    private var current: Bool { model.isCurrentBundle(item) }
    private var offline: Bool { item.offline == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: icon).frame(width: 16).foregroundStyle(Theme.accent)
                Text(item.kind.label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text)
                if current { Tag("current bundle", Theme.ready) }
                if offline { Tag("drive not connected", Theme.first) }
                Spacer()
            }
            Text(item.place).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.text2).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            Text(details).font(.caption).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            if let s = status { Text(s.0).font(.caption.weight(.semibold)).foregroundStyle(s.1) }
            HStack(spacing: 6) { buttons }.controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceHi.opacity(0.55)))
    }

    private var icon: String {
        switch item.kind { case .app: return "app.badge.checkmark"; case .pack: return "archivebox"; case .source: return "opticaldisc"; case .bundle: return "shippingbox"; case .oldRelease: return "clock.arrow.circlepath" }
    }
    private var details: String {
        var p: [String] = []
        if let v = item.version { p.append(item.kind == .app ? "game \(v)" : v) }
        if let s = item.stack, item.kind == .app { p.append(s.label) }
        if item.kind == .source { p.append(item.sourceForm == "dump" ? "dump folder" : ".pkg") }
        if let d = item.date { p.append(d.formatted(date: .abbreviated, time: .omitted)) }
        if let z = item.size { p.append(ScanReport.size(z)) }
        return p.joined(separator: "  ·  ")
    }
    private var fit: PackFit { FoundMerge.packFit(item, currentBundleID: model.bundle.bundleID, scan: model.scan) }
    private var owner: FoundItem? { FoundMerge.playBundle(for: item, scan: model.scan) }

    private var status: (String, Color)? {
        switch item.kind {
        case .pack:
            switch fit {
            case .fits: return ("fits the current bundle", Theme.ready)
            case .otherBundle(let v): return ("made for another bundle (\(v))", Theme.first)
            case .unknown: return ("bundle version not known", Theme.text2)
            }
        case .app:
            if current { return nil }
            if let o = owner { return ("runs with its own bundle: \(o.version ?? (o.path as NSString).lastPathComponent)", Theme.accent) }
            return (FoundMerge.needsBundleText(item), Theme.first)
        default: return nil
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }.disabled(offline)
        switch item.kind {
        case .source where !current:
            Button("Use source") { model.useSource(item, for: title.id) }.disabled(offline || !title.hasProfile)
            Button("Copy to bundle…") { copy() }.disabled(offline || !model.bundleOK)
        case .pack:
            Button("Install pack") { model.installPack(item) }
                .disabled(offline || !model.canStart || !model.caps.unpack || { if case .otherBundle = fit { return true }; return false }())
        case .app where !current:
            if let o = owner { Button("Play with this bundle") { model.playWith(o, title.id) }.disabled(!model.canStart) }
        default: EmptyView()
        }
    }

    private func copy() {
        let c = CopyPlan.check(source: item.url, bundle: model.bundle)
        let a = NSAlert()
        a.messageText = "Copy into the bundle?"
        if c.exists { a.informativeText = "\(c.destination.lastPathComponent) is already in games/. Nothing is overwritten."; a.runModal(); return }
        a.informativeText = "\(ScanReport.size(c.size)) will be copied to \(c.destination.path). Free space there: \(ScanReport.size(c.free))." + (c.enough ? "" : "\nNot enough room (about 2 GB of head room is kept).")
        if c.enough { a.addButton(withTitle: "Copy") }
        a.addButton(withTitle: "Cancel")
        if c.enough, a.runModal() == .alertFirstButtonReturn { model.copyIntoBundle(item, check: c) } else if !c.enough { a.runModal() }
    }
}

private struct Tag: View {
    let text: String; let color: Color
    init(_ t: String, _ c: Color) { text = t; color = c }
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(color.opacity(0.15)))
    }
}
