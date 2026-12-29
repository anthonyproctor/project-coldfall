#if canImport(Darwin)
import Foundation

/// The program every held desk answers to, so an update doesn't cut desks off
/// from the home network.
///
/// macOS decides whether a program may reach devices on the local network by
/// the app responsible for it (see LocalNetwork), and for a desk that was the
/// Coldfall that started it. Once that quit there was nobody to ask about, so
/// each update left every running desk with "No route to host" until it was
/// restarted. Now a small app, Coldfall Desks, starts the holders instead. It
/// has no window, is opened through LaunchServices so it answers for itself,
/// carries Coldfall's own identity so what was granted to Coldfall (home
/// network, Full Disk Access, the microphone) holds for desks too, and runs
/// from a copy outside the app, so an update never replaces it while it runs.
/// Tried 2026-12-28 with stand-ins: a desk it started kept the router while
/// the main app quit, was replaced by another build and came back.
///
/// It only ever does one thing, start a holder, for this account. When
/// nothing is held any more it leaves, and the next one is the new version's.
/// Without it (a bare build, an ad hoc signature, a keeper that won't start)
/// a holder is started the way it always was.
public enum Keeper {

    /// Bumped when an older keeper couldn't do what is asked of it.
    public static let version = 1
    /// Set for `coldfall-holder attach` when a keeper should be there.
    public static let envKey = "COLDFALL_KEEPER"
    /// Leaves after this long with nothing held.
    public static let idle: TimeInterval = 90
    static let maxFrame = 4 << 20

    /// Inside the holders' folder: private to this account, gone with it.
    /// A folder, so a desk called "keeper" can't collide with it.
    public static func dir(_ root: String = Holder.root) -> String { (root as NSString).appendingPathComponent("keeper") }
    public static func socketPath(_ root: String = Holder.root) -> String { (dir(root) as NSString).appendingPathComponent("s") }

    public struct Ask: Codable, Equatable {
        public var version = Keeper.version
        /// "hello", or "start".
        public var action: String
        public var desk: String?
        public var program: [String]?
        public var env: [String: String]?
        public var cwd: String?
        public init(action: String, desk: String? = nil, program: [String]? = nil, env: [String: String]? = nil, cwd: String? = nil) {
            self.action = action; self.desk = desk; self.program = program; self.env = env; self.cwd = cwd
        }
    }

    public struct Reply: Codable, Equatable {
        public var version = Keeper.version
        public var pid: Int32
        public var ok: Bool
        public var why: String?
    }

    /// Why a start can't be done, or nil.
    public static func problem(_ a: Ask) -> String? {
        if a.version > version { return "asked by a newer Coldfall" }
        guard let d = a.desk, !d.isEmpty else { return "no desk" }
        guard let p = a.program, let first = p.first, first.hasPrefix("/") else { return "no program" }
        return nil
    }

    /// Where Coldfall itself is, noted beside the copies each time it looks
    /// for a keeper, for one that is opened in its place.
    public static func note(appPath: String, in dir: String) {
        try? (appPath + "\n").write(toFile: (dir as NSString).appendingPathComponent("coldfall"), atomically: true, encoding: .utf8)
    }
    public static func appPath(in dir: String) -> String? {
        guard let p = (try? String(contentsOfFile: (dir as NSString).appendingPathComponent("coldfall"), encoding: .utf8))?
            .trimmingCharacters(in: .newlines), p.hasPrefix("/"), p.hasSuffix(".app"),
            // Never itself, which would go round for ever.
            !p.hasPrefix(dir), FileManager.default.fileExists(atPath: p) else { return nil }
        return p
    }

    /// A short name for these bytes, the same each time.
    public static func fingerprint(_ parts: [Data]) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for p in parts { for b in p { h = (h ^ UInt64(b)) &* 0x100000001b3 }; h = (h ^ UInt64(p.count)) &* 0x100000001b3 }
        return String(format: "%016llx", h)
    }

    // MARK: - asking

    /// Ask the keeper, and wait up to `timeout` for its answer. Nil: there is none.
    public static func ask(_ a: Ask, root: String = Holder.root, timeout: TimeInterval = 2) -> Reply? {
        guard let fd = Holder.connect(socketPath(root)) else { return nil }
        defer { close(fd) }
        limit(fd, timeout)
        guard let d = try? JSONEncoder().encode(a), send(fd, d), let r = receive(fd) else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: r)
    }

    /// The running keeper's process, or nil.
    public static func pid(root: String = Holder.root) -> Int32? { ask(Ask(action: "hello"), root: root)?.pid }

    static func limit(_ fd: Int32, _ s: TimeInterval) {
        var t = timeval(tv_sec: Int(s), tv_usec: Int32((s - s.rounded(.down)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Four bytes of length, then that many of JSON.
    static func send(_ fd: Int32, _ d: Data) -> Bool {
        guard d.count <= maxFrame else { return false }
        let n = UInt32(d.count)
        let all = [UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] + [UInt8](d)
        var off = 0
        while off < all.count {
            let w = all[off...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if w < 0, errno == EINTR { continue }
            if w <= 0 { return false }
            off += w
        }
        return true
    }

    static func receive(_ fd: Int32) -> Data? {
        func take(_ n: Int) -> [UInt8]? {
            var out = [UInt8](repeating: 0, count: n), off = 0
            while off < n {
                let r = out.withUnsafeMutableBytes { read(fd, $0.baseAddress! + off, n - off) }
                if r < 0, errno == EINTR { continue }
                if r <= 0 { return nil }
                off += r
            }
            return out
        }
        guard let h = take(4) else { return nil }
        let n = h.reduce(0) { $0 << 8 | Int($1) }
        guard n > 0, n <= maxFrame, let b = take(n) else { return nil }
        return Data(b)
    }

    // MARK: - the keeper itself

    /// Answer until nothing has been held for `idle`. Returns at once when
    /// another keeper has this folder. `start` starts a holder.
    public static func serve(root: String = Holder.root, idle: TimeInterval = Keeper.idle, start: (Ask) -> Bool) {
        signal(SIGPIPE, SIG_IGN)
        let path = socketPath(root)
        guard Holder.ensureRoot(root), Holder.ensureRoot(dir(root)), Holder.fits(path) else { return }
        // One per folder, by a lock kept for its whole life (as a holder does).
        let lock = open((dir(root) as NSString).appendingPathComponent("lock"), O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }
        unlink(path)        // ours to replace, now that the lock is ours
        let l = socket(AF_UNIX, SOCK_STREAM, 0)
        guard l >= 0 else { return }
        defer { close(l); unlink(path) }
        _ = fcntl(l, F_SETFD, FD_CLOEXEC)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in path.utf8.enumerated() { raw[i] = b }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(l, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(l, 8) == 0 else { return }
        chmod(path, 0o600)

        var wanted = Date()          // last asked for, or last seen holding something
        while true {
            var p = pollfd(fd: l, events: Int16(POLLIN), revents: 0)
            let n = poll(&p, 1, Int32(min(idle, 10) * 1000 / 2))
            if n > 0 {
                let c = accept(l, nil, nil)
                guard c >= 0 else { continue }
                _ = fcntl(c, F_SETFD, FD_CLOEXEC)
                var one: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                limit(c, 2)
                answer(c, start: start) { wanted = Date() }
                close(c)
            }
            guard Date().timeIntervalSince(wanted) >= idle else { continue }
            if Holder.held(root: root).isEmpty { return }
            wanted = Date()
        }
    }

    private static func answer(_ c: Int32, start: (Ask) -> Bool, asked: () -> Void) {
        // The folder is 0700; this is the second lock on the same door.
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(c, &uid, &gid) == 0, uid == getuid(),
              let d = receive(c), let a = try? JSONDecoder().decode(Ask.self, from: d) else { return }
        var r = Reply(pid: getpid(), ok: true)
        if a.action == "start" {
            asked()
            if let why = problem(a) { r.ok = false; r.why = why }
            else if !start(a) { r.ok = false; r.why = "couldn't start the holder" }
        } else if a.action != "hello" { r.ok = false; r.why = "unknown request" }
        if let out = try? JSONEncoder().encode(r) { _ = send(c, out) }
    }
}

extension Holder {
    /// Start `coldfall-holder serve` detached: its own session, no terminal, quiet.
    ///
    /// Through a shell that backgrounds it and exits at once, so the holder
    /// belongs to launchd from its first moment rather than to whoever
    /// started it (and through it to Coldfall). A holder left under the app was part of
    /// the app's process tree: anything that ended that tree, a cleanup
    /// script or a force quit, took every held desk with it, which is the
    /// one thing a holder exists to prevent.
    @discardableResult
    public static func launch(holder: String, desk: String, program: [String],
                              env: [String: String] = ProcessInfo.processInfo.environment, cwd: String? = nil) -> Bool {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var fa: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fa)
        for target: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&fa, target, "/dev/null", target == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        var here = ObjCBool(false)
        if let d = cwd, FileManager.default.fileExists(atPath: d, isDirectory: &here), here.boolValue {
            posix_spawn_file_actions_addchdir_np(&fa, d)
        }
        var env = env
        env.removeValue(forKey: Keeper.envKey)       // for attach, not for the desk
        var cargs = (["/bin/sh", "-c", "\"$0\" \"$@\" &", holder, "serve", desk, "--"] + program).map { strdup($0) } + [nil]
        var cenv = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, "/bin/sh", &fa, &attr, &cargs, &cenv)
        for p in cargs + cenv { free(p) }
        posix_spawn_file_actions_destroy(&fa)
        posix_spawnattr_destroy(&attr)
        // The shell is gone as soon as it has started the holder: collect it.
        if rc == 0, pid > 0 { var st: Int32 = 0; while waitpid(pid, &st, 0) < 0 && errno == EINTR {} }
        return rc == 0
    }
}
#endif
