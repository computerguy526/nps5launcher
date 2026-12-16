// "Footage" art: a frame from the player's own runs (scratch/runs/<ID>/<tag>/frames/frame_NNN.bmp|png, written by the runner).
// The newest player run (release_play_*) with frames is preferred, else the newest run with frames. A mid-run frame is picked by a cheap
// "interest" score (brightness not near black/white, plenty of contrast) on 48-px thumbnails, so loading screens and fades lose.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum FrameArt {
    static let exts: Set<String> = ["bmp", "png", "jpg", "jpeg"]

    /// Frames of the newest run with frames, in order.
    public static func frames(bundle: PlayBundle, title: String) -> [URL] {
        let fm = FileManager.default
        let runs = bundle.scratch.appendingPathComponent("runs/\(title)")
        let tags = ((try? fm.contentsOfDirectory(atPath: runs.path)) ?? []).filter { !$0.hasPrefix(".") }
        func date(_ t: String) -> Date { (try? fm.attributesOfItem(atPath: runs.appendingPathComponent(t).path))?[.modificationDate] as? Date ?? .distantPast }
        let ordered = tags.sorted { a, b in
            let pa = a.hasPrefix("release_play_"), pb = b.hasPrefix("release_play_")
            return pa != pb ? pa : date(a) > date(b)
        }
        for t in ordered {
            let fd = runs.appendingPathComponent(t).appendingPathComponent("frames")
            let fs = ((try? fm.contentsOfDirectory(atPath: fd.path)) ?? []).filter { exts.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
            if !fs.isEmpty { return fs.map { fd.appendingPathComponent($0) } }
        }
        return []
    }

    /// The most interesting of up to `samples` frames from the middle of the run (35 % .. 90 %).
    public static func pick(_ frames: [URL], samples: Int = 9) -> URL? {
        guard !frames.isEmpty else { return nil }
        let lo = frames.count * 35 / 100, hi = max(lo, frames.count * 90 / 100 - 1)
        let n = min(samples, hi - lo + 1)
        let cands = (0..<n).map { frames[lo + ($0 * max(0, hi - lo)) / max(1, n - 1)] }
        let scored = cands.compactMap { u in score(u).map { (u, $0) } }
        return scored.max { $0.1 < $1.1 }?.0 ?? cands[cands.count / 2]
    }

    /// Contrast (luma standard deviation) weighted down for frames that are mostly dark or blown out. nil = unreadable.
    public static func score(_ url: URL) -> Double? {
        guard let cg = thumbnail(url, max: 48) else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0, sq = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let y = 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])
            sum += y; sq += y * y
        }
        let n = Double(w * h), mean = sum / n, sd = (max(0, sq / n - mean * mean)).squareRoot()
        let exposure = 1 - abs(mean - 120) / 120          // 1 at mid grey, 0 at black or white
        return sd * max(0.05, exposure)
    }

    static func thumbnail(_ url: URL, max: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max, kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary)
    }

    public enum Crop { case square, wide }

    /// The frame cropped to the box front (square, centre) or kept wide, written as PNG.
    @discardableResult
    public static func write(_ frame: URL, crop: Crop, to out: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(frame as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return false }
        var r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        if crop == .square {
            let s = min(img.width, img.height)
            r = CGRect(x: (img.width - s) / 2, y: (img.height - s) / 2, width: s, height: s)
        }
        guard let c = img.cropping(to: r) else { return false }
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dst, c, nil)
        return CGImageDestinationFinalize(dst)
    }

    /// The auto backdrop: the picked frame of the newest run, kept in `dir` as frame-backdrop.png, redone when the run changes.
    public static func backdrop(bundle: PlayBundle, title: String, dir: URL) -> URL? {
        let fs = frames(bundle: bundle, title: title)
        guard let f = pick(fs) else { return nil }
        let out = dir.appendingPathComponent("frame-backdrop.png"), stampURL = dir.appendingPathComponent("frame.stamp")
        if (try? String(contentsOf: stampURL, encoding: .utf8)) == f.path, FileManager.default.fileExists(atPath: out.path) { return out }
        guard write(f, crop: .wide, to: out) else { return nil }
        try? f.path.write(to: stampURL, atomically: true, encoding: .utf8)
        return out
    }
}
