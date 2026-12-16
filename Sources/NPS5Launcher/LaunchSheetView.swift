import SwiftUI
import LauncherCore

/// "Where and how": the question Play asks when nothing is saved for the game. Display (only with several screens), Full screen or Window
/// (+ size), "Remember for this game". Keyboard: arrows pick display / mode, Return plays, Esc cancels; controller: d-pad, A, B, shoulders = size.
struct LaunchSheetView: View {
    let titleName: String
    let reason: LaunchAsk
    @Binding var draft: LaunchDraft
    var onPlay: () -> Void
    var onSkip: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(titleName).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(subtitle).font(.system(size: 12.5)).foregroundStyle(reasonColor)
            }
            if draft.multiple {
                section("DISPLAY") {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(draft.displays.enumerated()), id: \.element.uuid) { i, d in
                            DisplayCard(display: d, selected: draft.selected == i).onTapGesture { draft.selected = i }
                        }
                    }
                }
            }
            section("SHOW AS") {
                HStack(spacing: 10) {
                    modeCard(.fullscreen, "Full screen", "rectangle.inset.filled")
                    modeCard(.window, "Window", "macwindow")
                }
                if draft.mode == .window {
                    HStack(spacing: 10) {
                        Text("Size").foregroundStyle(Theme.text2)
                        Slider(value: Binding(get: { Double(draft.percent) }, set: { draft.percent = Int($0.rounded()) }),
                               in: Double(LaunchChoice.minPercent)...100, step: 1)
                        Text("\(draft.percent) %").monospacedDigit().foregroundStyle(Theme.text).frame(width: 46, alignment: .trailing)
                    }
                    .font(.system(size: 12.5)).padding(.top, 4)
                }
            }
            Toggle(isOn: $draft.remember) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Remember for this game").foregroundStyle(Theme.text)
                    Text("Change it later in the game's details (Display), or Option-click Play to ask again.").font(.caption).foregroundStyle(Theme.text2)
                }
            }
            .toggleStyle(.checkbox)
            HStack {
                Button("Skip: 80 % window") { onSkip() }.buttonStyle(.link).foregroundStyle(Theme.text2)
                    .help("Launch now as a window at 80 % on the main screen; nothing is saved")
                Spacer()
                Button("Cancel") { onCancel() }.keyboardShortcut(.cancelAction)
                Button { onPlay() } label: { Label("Play", systemImage: "play.fill").frame(minWidth: 70) }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: draft.multiple ? max(440, CGFloat(draft.displays.count) * 172 + 48) : 440)
        .background(Theme.surface)
        .preferredColorScheme(.dark)
        .focusable().focusEffectDisabled()
        .onKeyPress(.leftArrow) { draft.cycleDisplay(-1); return .handled }
        .onKeyPress(.rightArrow) { draft.cycleDisplay(1); return .handled }
        .onKeyPress(.upArrow) { draft.toggleMode(); return .handled }
        .onKeyPress(.downArrow) { draft.toggleMode(); return .handled }
    }

    private var subtitle: String {
        switch reason {
        case .first: return "Where should it open, and how?"
        case .requested: return "Where should it open this time?"
        case .missingDisplay(let n): return "\(n) is not connected. Pick another display."
        }
    }
    private var reasonColor: Color { if case .missingDisplay = reason { return Theme.first }; return Theme.text2 }

    private func section<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.text2)
            content()
        }
    }

    private func modeCard(_ m: LaunchMode, _ label: String, _ icon: String) -> some View {
        let on = draft.mode == m
        return VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(on ? Theme.accent : Theme.text2)
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Theme.accent.opacity(0.16) : Theme.surfaceHi))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 2 : 1))
        .contentShape(Rectangle()).onTapGesture { draft.mode = m }
    }
}

/// A display as a small screen: proportional thumbnail (a window outline at the chosen size when windowed is on the sheet), name, size, tags.
struct DisplayCard: View {
    let display: DisplayInfo
    let selected: Bool
    var body: some View {
        let aspect = CGFloat(max(1, display.width)) / CGFloat(max(1, display.height))
        VStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.55), Theme.shaders.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
                .aspectRatio(aspect, contentMode: .fit).frame(height: 62)
                .overlay { Image(systemName: display.isBuiltin ? "laptopcomputer" : "display").font(.system(size: 18)).foregroundStyle(.white.opacity(0.8)) }
            Text(display.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text(tags).font(.system(size: 10.5)).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .padding(10).frame(width: 160)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Theme.accent.opacity(0.16) : Theme.surfaceHi))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
    }
    private var tags: String {
        var t = ["\(display.width) × \(display.height)"]
        if display.isBuiltin { t.append("Built-in") }
        if display.isMain { t.append("Main") }
        return t.joined(separator: " · ")
    }
}

/// The detail panel's Display section: what is saved for this game, and the way to change it.
struct DisplaySection: View {
    @ObservedObject var model: LibraryModel
    let title: Title
    var body: some View {
        let o = model.override(title.id)
        let displays = Displays.current()
        let c = LaunchPolicy.effective(o, displays: displays)
        let ask = o.launchAsk == true
        VStack(alignment: .leading, spacing: 8) {
            Text("DISPLAY").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.text2)
            if displays.count > 1 {
                Picker("Screen", selection: Binding(get: { c.displayUUID ?? "" }, set: { u in
                    model.setOverride(title.id) { var n = LaunchPolicy.effective($0, displays: displays); n.displayUUID = u.isEmpty ? nil : u; LaunchPolicy.remember(n, displays: displays, in: &$0) }
                })) {
                    ForEach(displays, id: \.uuid) { d in Text(d.name + (d.isBuiltin ? " (built-in)" : "")).tag(d.isMain ? "" : d.uuid) }
                }
                .disabled(ask)
            }
            Picker("Show as", selection: Binding(get: { c.mode }, set: { m in
                model.setOverride(title.id) { var n = LaunchPolicy.effective($0, displays: displays); n.mode = m; LaunchPolicy.remember(n, displays: displays, in: &$0) }
            })) { Text("Window").tag(LaunchMode.window); Text("Full screen").tag(LaunchMode.fullscreen) }
            .pickerStyle(.segmented).labelsHidden().disabled(ask)
            if c.mode == .window {
                HStack {
                    Slider(value: Binding(get: { Double(c.percent) }, set: { v in
                        model.setOverride(title.id) { var n = LaunchPolicy.effective($0, displays: displays); n.percent = Int(v.rounded()); LaunchPolicy.remember(n, displays: displays, in: &$0) }
                    }), in: Double(LaunchChoice.minPercent)...100, step: 1).disabled(ask)
                    Text("\(c.percent) %").monospacedDigit().font(.system(size: 12)).foregroundStyle(Theme.text2).frame(width: 44, alignment: .trailing)
                }
            }
            Toggle("Ask every time", isOn: Binding(get: { ask }, set: { on in model.setOverride(title.id) { $0.launchAsk = on ? true : nil } }))
                .toggleStyle(.switch)
            Text(o.launchMode == nil && !ask ? "Not chosen yet: Play asks. Skipping opens an 80 % window on the main screen." : "Option-click or long-press Play to ask again.")
                .font(.caption).foregroundStyle(Theme.text2)
        }
        .font(.system(size: 12.5)).controlSize(.small)
        .disabled(model.job != nil)
    }
}
