// The launcher's own icon, drawn in code (our artwork only): a dark rounded tile with three stacked game cases in the accent colours and a
// play triangle on the front one. scripts/make_app.sh renders it at every iconset size (--render-icon) and turns it into AppIcon.icns.
import SwiftUI
import AppKit

struct AppIconArt: View {
    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x1B2233), Color(hex: 0x07090D)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: s * 0.225, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: s * 0.008))
                    .frame(width: s * 0.82, height: s * 0.82)
                    .shadow(color: .black.opacity(0.4), radius: s * 0.02, y: s * 0.01)
                caseShape(s, Color(hex: 0xA98BFF), Color(hex: 0x5B3FD0)).rotationEffect(.degrees(-14)).offset(x: -s * 0.11, y: s * 0.01)
                caseShape(s, Color(hex: 0x3DDC97), Color(hex: 0x10855A)).rotationEffect(.degrees(12)).offset(x: s * 0.11, y: s * 0.01)
                ZStack {
                    caseShape(s, Color(hex: 0x6FA6FF), Color(hex: 0x2E5FD6))
                    Image(systemName: "play.fill").font(.system(size: s * 0.13, weight: .black)).foregroundStyle(.white.opacity(0.95))
                        .offset(x: s * 0.01, y: s * 0.03)
                }
                .offset(y: -s * 0.02)
                .shadow(color: .black.opacity(0.45), radius: s * 0.03, y: s * 0.015)
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func caseShape(_ s: CGFloat, _ top: Color, _ bottom: Color) -> some View {
        RoundedRectangle(cornerRadius: s * 0.035, style: .continuous)
            .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.22)).frame(height: s * 0.045)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: s * 0.035, topTrailingRadius: s * 0.035, style: .continuous))
            }
            .frame(width: s * 0.30, height: s * 0.42)
    }
}

enum Render {
    /// Renders a SwiftUI view into a PNG at `scale` (offscreen, no window, no screen capture).
    @MainActor static func png<V: View>(_ view: V, size: CGSize, scale: CGFloat = 1, to url: URL) throws {
        let r = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        r.scale = scale
        r.isOpaque = false
        guard let cg = r.cgImage else { throw NSError(domain: "render", code: 1, userInfo: [NSLocalizedDescriptionKey: "ImageRenderer gave no image"]) }
        try write(cg, to: url)
    }
    static func write(_ cg: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let d = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "render", code: 2) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try d.write(to: url)
    }

    /// The iconset sizes iconutil wants.
    @MainActor static func iconset(to dir: URL) throws {
        for base in [16, 32, 128, 256, 512] {
            for k in [1, 2] {
                let name = k == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try png(AppIconArt(), size: CGSize(width: base, height: base), scale: CGFloat(k), to: dir.appendingPathComponent(name))
            }
        }
    }

    /// The whole window rendered offscreen through an NSHostingView (ScrollView / LazyVGrid / materials draw there; ImageRenderer leaves them out).
    @MainActor static func window<V: View>(_ view: V, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        w.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<30 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.03)) }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw NSError(domain: "render", code: 3) }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let cg = rep.cgImage else { throw NSError(domain: "render", code: 4) }
        try write(cg, to: url)
    }
}
