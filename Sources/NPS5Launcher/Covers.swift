import SwiftUI
import LauncherCore

/// A generated box front for a title without art: a gradient whose hue comes from the title ID, soft rings, the name set large.
struct PlaceholderCover: View {
    let id: String
    let name: String
    var body: some View {
        let h = Self.hue(id)
        ZStack {
            LinearGradient(colors: [Color(hue: h, saturation: 0.55, brightness: 0.42), Color(hue: (h + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { g in
                ZStack {
                    ForEach(0..<4) { i in
                        Circle().stroke(Color.white.opacity(0.07 - Double(i) * 0.012), lineWidth: 1.2)
                            .frame(width: g.size.width * (0.55 + CGFloat(i) * 0.35))
                    }
                }
                .position(x: g.size.width * 0.82, y: g.size.height * 0.2)
            }
            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                Text(name).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(0.92))
                    .lineLimit(3).minimumScaleFactor(0.6).shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                Text(id).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .clipped()
    }
    static func hue(_ id: String) -> Double {
        var x: UInt32 = 2166136261
        for b in id.utf8 { x = (x ^ UInt32(b)) &* 16777619 }   // FNV-1a: stable across launches (Swift's hashValue is not)
        return Double(x % 360) / 360
    }
}

/// The box front: the game's own icon0 if there is one, else the placeholder.
struct CoverArt: View {
    @ObservedObject var model: LibraryModel
    let title: Title
    var body: some View {
        if let img = model.front(title.id) {
            Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
        } else {
            PlaceholderCover(id: title.id, name: title.name)
        }
    }
}

/// One library tile: art on top, a caption below with the name and the state, like a game case on a shelf.
struct CoverTile: View {
    @ObservedObject var model: LibraryModel
    let title: Title
    let selected: Bool
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let running = model.job?.titleID == title.id ? model.job : nil
        VStack(spacing: 0) {
            CoverArt(model: model, title: title)
                .frame(width: Theme.tileWidth, height: Theme.artHeight)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if title.hasSave || title.bundleSave {
                        Image(systemName: "externaldrive.fill.badge.checkmark").font(.system(size: 11, weight: .semibold))
                            .padding(6).background(Circle().fill(.black.opacity(0.55))).foregroundStyle(.white.opacity(0.85)).padding(8)
                            .help(title.hasSave ? "Save on this Mac" : "The bundle carries a save")
                    }
                }
                .overlay(alignment: .bottom) {
                    if let j = running, let f = j.parser.fraction {
                        GeometryReader { g in
                            Rectangle().fill(Theme.color(j.parser.phase)).frame(width: g.size.width * f, height: 3)
                        }.frame(height: 3)
                    }
                }
            VStack(alignment: .leading, spacing: 7) {
                Text(title.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                if let j = running {
                    Chip(text: j.parser.phase.label, color: Theme.color(j.parser.phase), pulsing: true)
                } else {
                    Chip(text: title.state.label, color: Theme.color(title.state))
                }
            }
            .padding(12)
            .frame(width: Theme.tileWidth, height: Theme.captionHeight, alignment: .topLeading)
            .background(Theme.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 3 : 1))
        .shadow(color: selected ? Theme.accent.opacity(0.45) : .black.opacity(0.5), radius: selected ? 14 : (hover ? 24 : 10), y: hover ? 10 : 5)
        .opacity(title.state == .notInstalled ? 0.62 : 1)
        .scaleEffect(reduceMotion ? 1 : (hover || selected ? 1.04 : 1))
        .animation(Theme.hover, value: hover)
        .animation(Theme.hover, value: selected)
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title.name), \(title.state.label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
