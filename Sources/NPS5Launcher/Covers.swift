import SwiftUI
import LauncherCore

/// A generated box front for a title without art. Everything comes from a stable hash of the title ID: a two-hue gradient with a soft glow,
/// a faint pattern (rings, diagonal bands or a dot grid), a monogram emblem in one of three badge shapes, and the name set large.
struct PlaceholderCover: View {
    let id: String
    let name: String
    var body: some View {
        let x = Self.hash(id)
        let h = Double(x % 360) / 360, h2 = (h + 0.11 + Double((x >> 9) % 8) / 100).truncatingRemainder(dividingBy: 1)
        GeometryReader { g in
            let s = g.size
            ZStack {
                LinearGradient(colors: [Color(hue: h, saturation: 0.62, brightness: 0.50), Color(hue: h2, saturation: 0.78, brightness: 0.14)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(hue: (h + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.45, brightness: 1).opacity(0.28), .clear],
                               center: .init(x: 0.85, y: 0.12), startRadius: 0, endRadius: s.width * 0.9)
                pattern(Int((x >> 4) % 3), s).opacity(0.10)
                if s.width > 120 {
                    emblem(Int((x >> 7) % 3), size: s.width * 0.36, hue: h)
                        .position(x: s.width * 0.5, y: s.height * (name.isEmpty ? 0.5 : 0.36))
                }
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                if !name.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Spacer()
                        Text(name).font(.system(size: 19, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(0.95))
                            .lineLimit(2).minimumScaleFactor(0.6).shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                        Text(id).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
        }
        .clipped()
    }

    @ViewBuilder private func pattern(_ kind: Int, _ s: CGSize) -> some View {
        switch kind {
        case 0:
            ZStack { ForEach(0..<6) { i in Circle().stroke(.white, lineWidth: 1.2).frame(width: s.width * (0.3 + CGFloat(i) * 0.28)) } }
                .position(x: s.width * 0.85, y: s.height * 0.15)
        case 1:
            Canvas { c, size in
                var p = Path()
                for k in stride(from: -size.height, to: size.width, by: 22) { p.move(to: .init(x: k, y: size.height)); p.addLine(to: .init(x: k + size.height, y: 0)) }
                c.stroke(p, with: .color(.white), lineWidth: 6)
            }
        default:
            Canvas { c, size in
                for y in stride(from: 8.0, to: size.height, by: 16) { for x in stride(from: 8.0, to: size.width, by: 16) {
                    c.fill(Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)), with: .color(.white))
                } }
            }
        }
    }

    private func emblem(_ shape: Int, size: CGFloat, hue: Double) -> some View {
        let badge: AnyShape = shape == 0 ? AnyShape(Circle()) : shape == 1 ? AnyShape(RoundedRectangle(cornerRadius: size * 0.16).rotation(.degrees(45))) : AnyShape(Hexagon())
        return ZStack {
            badge.fill(.white.opacity(0.10))
            badge.stroke(.white.opacity(0.55), lineWidth: 2)
            badge.stroke(.white.opacity(0.18), lineWidth: 1).padding(size * 0.09)
            Text(Self.monogram(name.isEmpty ? id : name))
                .font(.system(size: size * 0.36, weight: .black, design: .rounded)).foregroundStyle(.white.opacity(0.92))
                .shadow(color: Color(hue: hue, saturation: 0.8, brightness: 0.3).opacity(0.8), radius: 6)
        }
        .frame(width: size * (shape == 1 ? 0.78 : 1), height: size * (shape == 1 ? 0.78 : 1))
    }

    static func monogram(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { !$0.isEmpty }
        let m = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        return m.isEmpty ? "?" : m
    }
    static func hash(_ id: String) -> UInt32 {
        var x: UInt32 = 2166136261
        for b in id.utf8 { x = (x ^ UInt32(b)) &* 16777619 }   // FNV-1a: stable across launches (Swift's hashValue is not)
        return x
    }
    static func hue(_ id: String) -> Double { Double(hash(id) % 360) / 360 }
}

struct Hexagon: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0..<6 {
            let a = Double(i) * .pi / 3 - .pi / 2
            let pt = CGPoint(x: r.midX + r.width / 2 * cos(a), y: r.midY + r.height / 2 * sin(a))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath(); return p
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
