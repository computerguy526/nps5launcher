// One play job: /bin/bash play ... in its own process group (so Stop reaches play and lets its trap stop what it started), stdin /dev/null,
// stdout + stderr into a log file. As nxnative's launcher.c: the tool is a child of the app (macOS privacy checks attribute its file access on
// external drives to the app), never exec'ed.
import Foundation
import Darwin

public final class PlayProcess {
    public let pid: pid_t
    public let log: URL
    public let started = Date()
    public private(set) var exitCode: Int32?
    private let lock = NSLock()
    private var onExit: ((Int32) -> Void)?

    /// Spawns `executable args` in `cwd`; output goes to `log` (the previous log of the same name is kept as .prev.log).
    public init(executable: String, args: [String], cwd: URL, log: URL, header: String? = nil, environment: [String: String]? = nil,
                onExit: @escaping (Int32) -> Void) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: log.path) {
            let prev = log.deletingPathExtension().appendingPathExtension("prev.log")
            try? fm.removeItem(at: prev); try? fm.moveItem(at: log, to: prev)
        }
        fm.createFile(atPath: log.path, contents: header.map { Data(($0 + "\n").utf8) })
        self.log = log
        self.onExit = onExit

        var fa: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&fa); defer { posix_spawn_file_actions_destroy(&fa) }
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 1, log.path, O_WRONLY | O_APPEND, 0o644)
        posix_spawn_file_actions_adddup2(&fa, 1, 2)
        posix_spawn_file_actions_addchdir_np(&fa, cwd.path)
        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr); defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setpgroup(&attr, 0)                                     // a new group, led by play
        var none = sigset_t(); sigemptyset(&none); posix_spawnattr_setsigmask(&attr, &none)
        var all = sigset_t(); sigfillset(&all); posix_spawnattr_setsigdefault(&attr, &all)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv = [executable] + args
        let env = (environment ?? ProcessInfo.processInfo.environment).map { "\($0.key)=\($0.value)" }
        var cargv = argv.map { strdup($0) } + [nil]
        var cenv = env.map { strdup($0) } + [nil]
        defer { cargv.forEach { free($0) }; cenv.forEach { free($0) } }
        var p: pid_t = 0
        let rc = posix_spawn(&p, executable, &fa, &attr, &cargv, &cenv)
        guard rc == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "cannot start \(executable): \(String(cString: strerror(rc)))"]) }
        pid = p
        Thread.detachNewThread { [self, p] in   // strong: the object lives until its process ends
            var st: Int32 = 0
            while waitpid(p, &st, 0) == -1 && errno == EINTR {}
            let code: Int32 = (st & 0x7f) == 0 ? (st >> 8) & 0xff : 128 + (st & 0x7f)   // WIFEXITED ? WEXITSTATUS : 128+signal (as a shell reports it)
            self.finished(code)
        }
    }

    private func finished(_ code: Int32) {
        lock.lock(); exitCode = code; let cb = onExit; onExit = nil; lock.unlock()
        DispatchQueue.main.async { cb?(code) }
    }

    public var running: Bool { lock.lock(); defer { lock.unlock() }; return exitCode == nil }

    /// SIGTERM to the whole group (play's trap stops its own jobs and frees its lock), SIGKILL after `grace` seconds if it is still there.
    public func stop(grace: TimeInterval = 20) {
        guard running else { return }
        kill(-pid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [weak self] in
            guard let self, self.running else { return }
            kill(-self.pid, SIGKILL)
        }
    }

    /// Text appended to the log since `offset` (at most `limit` bytes from the end), and the new offset.
    public static func readTail(_ url: URL, from offset: UInt64, limit: UInt64 = 256 * 1024) -> (String, UInt64) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return ("", offset) }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        if end <= offset { return ("", end < offset ? 0 : offset) }
        let start = max(offset, end > limit ? end - limit : 0)
        try? h.seek(toOffset: start)
        let d = (try? h.readToEnd()) ?? Data()
        return (String(decoding: d, as: UTF8.self), end)
    }
}
