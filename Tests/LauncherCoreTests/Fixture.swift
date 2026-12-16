// A synthetic bundle in a temporary folder: only the files the launcher reads (no game content, invented names).
import Foundation
@testable import LauncherCore

final class FixtureBundle {
    let root: URL
    let volumes: URL
    let fm = FileManager.default

    init() throws {
        let base = fm.temporaryDirectory.appendingPathComponent("nps5-launcher-tests-\(UUID().uuidString)")
        root = base.appendingPathComponent("bundle")
        volumes = base.appendingPathComponent("Volumes")
        try fm.createDirectory(at: root.appendingPathComponent("games/DLC"), withIntermediateDirectories: true)
        try fm.createDirectory(at: volumes, withIntermediateDirectories: true)
        try write("play", "#!/bin/bash\nsed -n 2,4p \"$0\"\n#   ./play GAME [--game PATH] [--dry-run] [--build-only] [--prepare-only]\n#   ./play --export-save GAME   ./play GAME --dlc FOLDER | --no-dlc\n", executable: true)
    }
    deinit { try? fm.removeItem(at: root.deletingLastPathComponent()) }

    var bundle: PlayBundle { PlayBundle(root: root) }

    @discardableResult
    func write(_ rel: String, _ text: String, executable: Bool = false) throws -> URL {
        let u = root.appendingPathComponent(rel)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
        if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path) }
        return u
    }
    func mkdir(_ rel: String) throws { try fm.createDirectory(at: root.appendingPathComponent(rel), withIntermediateDirectories: true) }

    func profile(_ id: String, name: String?) throws {
        try write("nativeps5/games/\(id)/game.tsv", "# synthetic profile\nkey\tvalue\n" + (name.map { "name\t\($0)\n" } ?? "") + "fps\t60\n")
    }
    /// A built app as play leaves it: scratch/apps/<name>.app with com.nativeps5.<ID>, an executable nps5-title, the .built marker.
    func builtApp(_ id: String, name: String, marker: Bool = true, executable: Bool = true) throws {
        let app = "scratch/apps/\(name).app/Contents"
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.nativeps5.\(id)", "CFBundleName": name], format: .xml, options: 0)
        try mkdir(app)
        try plist.write(to: root.appendingPathComponent("\(app)/Info.plist"))
        try write("\(app)/MacOS/nps5-title", "#!/bin/sh\n", executable: executable)
        if marker { try write("scratch/apps/.\(id).built", "2026-12-16 10:00:00\n") }
    }
    func pkg(_ name: String, contentID: String? = nil) throws {
        var d = Data([0x7F, 0x46, 0x49, 0x48]) + Data(repeating: 0, count: 0x3c)
        if let c = contentID { d += Data(c.utf8) }
        d += Data(repeating: 0xAB, count: 4096)
        try mkdir("games")
        try d.write(to: root.appendingPathComponent("games/\(name)"))
    }
    func dump(_ rel: String, titleID: String) throws {
        try write("\(rel)/sce_sys/param.json", "{\"titleId\": \"\(titleID)\", \"contentVersion\": \"01.000.000\"}")
        try write("\(rel)/eboot.bin", "synthetic")
    }
}
