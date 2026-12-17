import SwiftUI
import AppKit
import LauncherCore

/// "Check my Mac": the doctor's report as one plain line per thing, with a Fix button on each that is not right.
@MainActor
final class DoctorModel: ObservableObject {
    @Published var report: DoctorReport?
    @Published var checking = false
    @Published var copied: String?        // "the line is on your clipboard" note, shown under the item
    let context: () -> DoctorContext
    init(context: @escaping () -> DoctorContext) { self.context = context }

    func check() {
        checking = true
        let c = context()
        Task.detached {
            let r = Doctor.check(c)
            await MainActor.run { self.report = r; self.checking = false }
        }
    }

    /// Terminal fixes: copy the line and open Terminal; the player pastes and presses Return (nothing is run for them, no password is asked here).
    func perform(_ fix: DoctorFix, itemID: String, model: LibraryModel?) {
        switch fix.kind {
        case .terminal:
            guard let cmd = fix.command else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string)
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
            copied = itemID
        case .open:
            guard let t = fix.target else { return }
            if t.hasPrefix("/") { try? FileManager.default.createDirectory(atPath: t, withIntermediateDirectories: true); NSWorkspace.shared.open(URL(fileURLWithPath: t)) }
            else if let u = URL(string: t) { NSWorkspace.shared.open(u) }
        case .chooseBundle:
            if let m = model { BundlePicker.add(m); check() }
        }
    }
}

struct DoctorView: View {
    @ObservedObject var doctor: DoctorModel
    var model: LibraryModel?
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check my Mac").font(.system(size: 24, weight: .bold, design: .rounded))
                    Text(headline).foregroundStyle(Theme.text2)
                }
                Spacer()
                if doctor.checking { ProgressView().controlSize(.small) }
            }
            .padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(doctor.report?.items.filter { $0.status != .skipped || true } ?? []) { item in row(item) }
                }
            }
            HStack {
                Text("This only looks. Nothing is installed or changed unless you press a button and follow the steps.").font(.caption).foregroundStyle(Theme.text2)
                Spacer()
                Button("Check again") { doctor.check() }.disabled(doctor.checking)
                Button("Done") { onClose() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 14)
        }
        .padding(24)
        .frame(width: 640, height: 760)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .onAppear { if doctor.report == nil { doctor.check() } }
    }

    private var headline: String {
        guard let r = doctor.report else { return "Looking at your Mac…" }
        return r.ready ? "All good. You are ready to play." : "\(r.problems) thing\(r.problems == 1 ? "" : "s") to fix. Do them from the top; each has a button."
    }

    private func row(_ i: DoctorItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon(i.status)).foregroundStyle(color(i.status)).font(.system(size: 20)).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(i.title).font(.system(size: 14, weight: .semibold))
                Text(i.detail).font(.system(size: 13)).foregroundStyle(i.status == .skipped ? Theme.text2 : Theme.text).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(i.fixes.enumerated()), id: \.offset) { _, f in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Button(f.label) { doctor.perform(f, itemID: i.id, model: model) }.controlSize(.small)
                        if let c = f.command { Text(c).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text2).textSelection(.enabled).lineLimit(2) }
                    }
                    if let h = f.hint { Text(doctor.copied == i.id && f.kind == .terminal ? "Copied. Terminal is opening: paste with Cmd-V and press Return. " + h : h).font(.caption).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
    }

    private func icon(_ s: DoctorStatus) -> String {
        switch s { case .ok: return "checkmark.circle.fill"; case .problem: return "exclamationmark.circle.fill"; case .warn: return "info.circle.fill"; case .skipped: return "minus.circle" }
    }
    private func color(_ s: DoctorStatus) -> Color {
        switch s { case .ok: return Theme.ready; case .problem: return Theme.first; case .warn: return Theme.accent; case .skipped: return Theme.missing }
    }
}

/// The launcher's own version and the nativeps5 version it is made for (About).
enum AboutInfo {
    @MainActor static func show() {
        let c = Compat.current
        let credits = NSAttributedString(string: "Made for \(c.summary).\nFound nativeps5 outside that range? The launcher tells you at start.\nBundle ids it was tested with: \(c.bundleIds.joined(separator: ", ")).",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "nps5launcher", .applicationVersion: c.launcherVersion, .version: "", .credits: credits])
    }
}
