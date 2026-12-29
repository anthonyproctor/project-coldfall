import Foundation

/// Whether a held desk has lost the local network.
///
/// macOS lets a program reach devices on the home network (adb to a TV box,
/// a Pi, a printer) through the app responsible for it: for every desk, the
/// Coldfall that started it. A held desk outlives that Coldfall, and once it
/// has exited (a quit with Keep Running, an Update, a crash) the desk's
/// programs that aren't Apple's get "No route to host" on the local network,
/// and a new Coldfall doesn't give it back. Only starting the desk again does.
/// Tried 2026-12-20 on a copy of the app: the same desk reached the router
/// until its Coldfall was killed, then never again, relaunch or not. The
/// internet and Apple's own programs (ssh, ping, curl) are unaffected.
///
/// So a desk is cut off when its held shell answers to another process than
/// the one this Coldfall answers to. That is compared, not this Coldfall's
/// own pid, so a bare build started from a desk's shell (which answers to
/// the Coldfall that desk runs in) doesn't mark every desk.
public enum LocalNetwork {
    private typealias Lookup = @convention(c) (pid_t) -> pid_t
    private static let lookup: Lookup? = {
        guard let h = dlopen(nil, RTLD_NOW),
              let f = dlsym(h, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(f, to: Lookup.self)
    }()

    /// The process macOS holds responsible for `pid`, or nil when that
    /// can't be told (no such process, or no way to ask).
    public static func responsible(for pid: Int32) -> Int32? {
        guard pid > 0, let f = lookup else { return nil }
        let r = f(pid)
        return r > 0 ? r : nil
    }

    /// Whether a desk whose held shell answers to `desk` has lost the local
    /// network, when this Coldfall answers to `app`. Unknown is not cut off:
    /// a wrong "restart" is worse than none.
    /// A desk that answers to the running keeper (see Keeper) isn't cut off,
    /// whichever Coldfall this is.
    public static func cutOff(desk: Int32?, app: Int32?, keeper: Int32? = nil) -> Bool {
        guard let d = desk, let a = app else { return false }
        return d != a && d != keeper
    }

    /// Beside the desk's name.
    public static let note = "no local network"

    /// The tooltip line.
    public static let tip = "This desk was started by a Coldfall that has since quit, so macOS stopped its programs "
        + "reaching devices on your home network (adb, a Pi, a printer). The internet still works. "
        + "Right-click it and choose Restart Desk to get the network back."

    /// The menu entry's line underneath.
    public static let menuSubtitle = "Gets its home network back: macOS cut it off when the Coldfall that started it quit."

    /// The restart question's body; `after` is what starting it again brings back (Resume.afterRestart).
    public static func restartBody(after: String?) -> String {
        "Coldfall quit after this desk started, so macOS stopped its programs reaching devices on your home network. "
            + "Restarting it ends its processes and starts it again with the network back."
            + (after.map { "\n\n" + $0 } ?? "")
    }

    // MARK: before an update

    /// In the update window: what a relaunch does to the desks that keep
    /// running through it.
    public static func beforeUpdate(_ held: [String]) -> String {
        let one = held.count == 1
        let names = ListFormatter.localizedString(byJoining: held)
        return "\(names) \(one ? "keeps" : "keep") running, but macOS then cuts \(one ? "it" : "them") off from devices on your "
            + "home network (a TV, a Pi, a printer) until \(one ? "it's" : "each is") restarted. The internet still works."
    }
    /// The same, for desks that answer to the keeper.
    public static func keptThroughUpdate(_ kept: [String]) -> String {
        "\(ListFormatter.localizedString(byJoining: kept)) \(kept.count == 1 ? "keeps" : "keep") running through this, home network included."
    }
    public static func restartAfter(_ n: Int) -> String { n == 1 ? "Restart it afterwards, once it's quiet" : "Restart each one afterwards, once it's quiet" }

    /// Desks to restart after an update, as the Coldfall that updated left it.
    public struct Pending: Codable, Equatable {
        public var desks: [String], at: Double
        public init(desks: [String], at: Double) { self.desks = desks; self.at = at }
        /// Too long ago to still be what was asked for.
        public func stale(now: Double) -> Bool { now - at > 12 * 3600 || at > now + 60 }
    }

    /// Quiet this long, with nothing running in the background.
    public static let quiet: TimeInterval = 120

    public static func canRestart(cutOff: Bool, working: Bool, blocked: Bool, draft: Bool, wrapping: Bool, quiet q: TimeInterval, sinceKey: TimeInterval, jobs: Bool) -> Bool {
        cutOff && !working && !blocked && !draft && !wrapping && !jobs && q >= quiet && sinceKey >= quiet
    }

    /// Whether any process under `roots` is a command an agent has running:
    /// Claude starts each through a shell that reads its snapshot file. One
    /// still there while the desk is quiet is a background job.
    /// `ps`: "pid ppid command" lines.
    public static func hasJobs(roots: [Int32], ps: String) -> Bool {
        var kids: [Int32: [Int32]] = [:], jobs = Set<Int32>()
        for line in ps.split(separator: "\n") {
            let p = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard p.count == 3, let pid = Int32(p[0]), let up = Int32(p[1]) else { continue }
            kids[up, default: []].append(pid)
            if p[2].contains("/shell-snapshots/") { jobs.insert(pid) }
        }
        var todo = roots, seen = Set<Int32>()
        while let p = todo.popLast() {
            guard seen.insert(p).inserted else { continue }
            if jobs.contains(p) { return true }
            todo += kids[p] ?? []
        }
        return false
    }

    public static func readCommands() -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-axo", "pid=,ppid=,command="]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }
}
