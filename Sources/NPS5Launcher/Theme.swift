import SwiftUI
import LauncherCore

enum Theme {
    static let bg = Color(hex: 0x0A0C11)
    static let surface = Color(hex: 0x141821)
    static let surfaceHi = Color(hex: 0x1D2330)
    static let line = Color.white.opacity(0.08)
    static let text = Color(hex: 0xF2F4F8)
    static let text2 = Color(hex: 0x9AA3B2)
    static let accent = Color(hex: 0x4C8DFF)
    static let ready = Color(hex: 0x3DDC97)
    static let first = Color(hex: 0xFFB547)
    static let shaders = Color(hex: 0xA98BFF)
    static let missing = Color(hex: 0x6B7280)
    static let danger = Color(hex: 0xFF5D5D)

    static let tileWidth: CGFloat = 200
    static let artHeight: CGFloat = 200
    static let captionHeight: CGFloat = 100
    static let gridSpacing: CGFloat = 28
    static let margin: CGFloat = 32
    static let detailWidth: CGFloat = 360

    static func color(_ s: TitleState) -> Color {
        switch s {
        case .notInstalled: return missing
        case .foundElsewhere: return accent
        case .needsFirstStart: return first
        case .needsShaders: return shaders
        case .ready: return ready
        }
    }
    static func color(_ p: JobPhase) -> Color {
        switch p {
        case .preparing, .consoleVars: return shaders
        default: return accent
        }
    }
    static let hover = Animation.spring(response: 0.28, dampingFraction: 0.8)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255, opacity: alpha)
    }
}

/// A small uppercase status pill.
struct Chip: View {
    let text: String
    let color: Color
    var pulsing = false
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6).opacity(pulsing && dim ? 0.35 : 1)
            Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(color)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.14)))
        .onAppear {
            guard pulsing, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}
