// Live progress from play's output. play's lines are written for people (nxnative's frontends.md: "treat log lines as diagnostics, not as an
// interface"), so only a few stable banners are recognised and everything else is shown as the raw last line. A changed wording degrades to
// "the last line", never to a wrong state; the exit code stays the authority.
//
// What play prints (tools/files/play):
//   === First start: translating your game on this Mac (15-40 minutes ...) ===
//   \r[ 123s] [ps4-recomp] [ 812/2400] ...           run_bg: a carriage-return status line every 5 s
//   translated in 1534 s
//   === Making the Unreal console-variable list ... ===
//   === Preparing the shader cache (first start only, 10-20 minutes) ... ===
//   === Starting <name>. The warm-up window closes by itself - that is not a crash. ===
//   packing <name> (<ID>) -> <zip>   /   unpacking <zip> ...   /   exported: <zip>
import Foundation

public enum JobPhase: String, Equatable {
    case starting, translating, consoleVars, preparing, playing, packing, unpacking, exporting, makingApp, finished
    public var label: String {
        switch self {
        case .starting: return "Starting…"
        case .translating: return "Translating"
        case .consoleVars: return "Reading the engine's settings"
        case .preparing: return "Compiling shaders"
        case .playing: return "Playing"
        case .packing: return "Packing"
        case .unpacking: return "Installing pack"
        case .exporting: return "Exporting save"
        case .makingApp: return "Making the app"
        case .finished: return "Finished"
        }
    }
}

public struct ProgressParser {
    public private(set) var phase: JobPhase = .starting
    public private(set) var phaseStart: Date
    public private(set) var lastLine = ""
    public private(set) var fraction: Double?
    public private(set) var toolSeconds: Int?   // play's own [ Ns] counter
    private var pending = ""                    // a line not ended yet

    public init(start: Date = Date()) { phaseStart = start }

    static let banners: [(String, JobPhase)] = [
        ("=== First start: translating", .translating),
        ("=== Making the Unreal console-variable list", .consoleVars),
        ("=== Preparing the shader cache", .preparing),
        ("=== Starting ", .playing),
        ("packing ", .packing),
        ("unpacking ", .unpacking),
        ("exported: ", .exporting),
    ]
    static let counter = try! NSRegularExpression(pattern: #"\[\s*(\d+)\s*/\s*(\d+)\s*\]|\b(\d+)\s*/\s*(\d+)\b|\b(\d{1,3}(?:\.\d+)?)\s?%"#)
    static let secs = try! NSRegularExpression(pattern: #"^\[\s*(\d+)s\]\s?"#)

    /// Feed newly appended log text (it may end in the middle of a line).
    public mutating func feed(_ text: String, now: Date = Date()) {
        let all = pending + text
        // \r starts a new status segment just like \n does (run_bg rewrites its line with \r)
        var segs = all.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init)
        pending = segs.removeLast()
        for s in segs { consume(s, now: now) }
        if !pending.trimmingCharacters(in: .whitespaces).isEmpty { show(pending) }   // a status line without its end yet: show it, keep it pending
    }

    mutating func consume(_ raw: String, now: Date) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        for (prefix, p) in Self.banners where s.hasPrefix(prefix) {
            if p != phase { phase = p; phaseStart = now; fraction = nil; toolSeconds = nil }
            break
        }
        show(s)
    }

    mutating func show(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespaces)
        let r = NSRange(s.startIndex..., in: s)
        if let m = Self.secs.firstMatch(in: s, range: r), let rr = Range(m.range, in: s), let n = Range(m.range(at: 1), in: s) {
            toolSeconds = Int(s[n]); s.removeSubrange(rr)
        }
        if s.isEmpty { return }
        lastLine = s.hasPrefix("=== ") ? s.replacingOccurrences(of: "===", with: "").trimmingCharacters(in: .whitespaces) : s
        if let f = Self.fraction(in: s) { fraction = f }
    }

    static func fraction(in s: String) -> Double? {
        let r = NSRange(s.startIndex..., in: s)
        guard let m = counter.firstMatch(in: s, range: r) else { return nil }
        func g(_ i: Int) -> Double? { Range(m.range(at: i), in: s).flatMap { Double(s[$0]) } }
        if let a = g(1), let b = g(2), b > 0 { return min(1, a / b) }
        if let a = g(3), let b = g(4), b > 0, a <= b { return min(1, a / b) }
        if let p = g(5), p <= 100 { return p / 100 }
        return nil
    }

    /// A job that does not print play's banners (the app maker) names its phase itself.
    public mutating func begin(_ p: JobPhase, now: Date = Date()) { phase = p; phaseStart = now; fraction = nil; toolSeconds = nil }

    public mutating func finish() { phase = .finished; fraction = nil }

    /// "Translating… 12 min", "Compiling shaders… 41 %", "Playing".
    public func summary(now: Date = Date()) -> String {
        switch phase {
        case .playing, .finished, .starting: return phase.label
        default:
            var s = phase.label + "…"
            if let f = fraction { s += " \(Int((f * 100).rounded())) %" }
            let mins = Int(now.timeIntervalSince(phaseStart) / 60)
            s += mins < 1 ? " under a minute" : " \(mins) min"
            return s
        }
    }
}
