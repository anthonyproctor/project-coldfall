import Foundation

/// Whether a running desk's agent is an older build than the one installed.
///
/// An agent updates itself on disk while its desks keep running, and a
/// running desk keeps the build it started on until it is restarted: on
/// 2026-12-02 four of seven Claude desks were still on 2.1.332 a day after
/// 2.1.334 (with fixes for MCP servers burning CPU and memory) was installed.
/// Nothing on screen said so.
///
/// Claude Code keeps each version as its own file
/// (`~/.local/share/claude/versions/2.1.334`) and Codex its own folder
/// (`releases/0.169.0-aarch64-apple-darwin/bin/codex`), with the command on
/// PATH a link to the newest. So the program the desk's agent runs (from
/// `proc_pidpath`) is compared with where the command points now: the same
/// path with only the version parts different means an older build. A CLI
/// replaced in place (same path) counts when the file changed after the
/// process started. Anything else, such as a CLI that runs under `node`, is
/// not judged: a wrong "restart" note is worse than none.
public enum AgentBuild {
    public struct Behind: Equatable {
        /// The versions, when the paths carry them.
        public let running: String?
        public let installed: String?
        public init(running: String?, installed: String?) { self.running = running; self.installed = installed }

        /// Beside the desk's name, where the rail has room for little more
        /// than this; the versions are in the tooltip.
        public var note: String { "out of date" }

        /// The tooltip line, for `agent` ("Claude Code").
        public func tip(agent: String) -> String {
            let what: String
            if let r = running, let i = installed {
                what = "This desk runs \(agent) \(r); \(i) is installed."
            } else {
                what = "\(agent) was updated after this desk started, and the desk still runs the old one."
            }
            return what + " Stop the desk and click it to start it again on the new one; it picks the conversation up."
        }
    }

    /// The version a path part starts with: "2.1.334" → "2.1.334",
    /// "0.169.0-aarch64-apple-darwin" → "0.169.0". Nil for other parts.
    static func version(_ part: Substring) -> String? {
        var out = "", dots = 0, lastDigit = false
        for c in part {
            if c.isASCII && c.isNumber { out.append(c); lastDigit = true }
            else if c == ".", lastDigit { out.append(c); dots += 1; lastDigit = false }
            else { break }
        }
        if out.hasSuffix(".") { out.removeLast(); dots -= 1 }
        return dots >= 1 && !out.isEmpty ? out : nil
    }

    /// Whether `running` is an older build than `installed` (both full paths
    /// to the program), with `started` and `modified` (seconds since 1970)
    /// for a program replaced in place.
    public static func behind(running: String, installed: String,
                              started: Double? = nil, modified: Double? = nil) -> Behind? {
        if running == installed {
            guard let s = started, let m = modified, m > s + 1 else { return nil }
            return Behind(running: nil, installed: nil)
        }
        let a = running.split(separator: "/", omittingEmptySubsequences: false)
        let b = installed.split(separator: "/", omittingEmptySubsequences: false)
        guard a.count == b.count else { return nil }
        var from: String?, to: String?
        for (x, y) in zip(a, b) where x != y {
            // Only version parts may differ, and the installed one must be newer.
            guard let vx = version(x), let vy = version(y) else { return nil }
            guard from == nil else { continue }
            from = vx; to = vy
        }
        guard let f = from, let t = to, newer(t, than: f) else { return nil }
        return Behind(running: f, installed: t)
    }

    /// "2.1.334" is newer than "2.1.332"; "0.10.0" than "0.9.9".
    public static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// The program a process runs, as a full path.
    public static func exePath(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    /// When a file last changed (seconds since 1970).
    public static func modified(_ path: String) -> Double? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970
    }

    /// Where a command on PATH really is, links followed.
    public static func resolve(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// A running desk's agent against the installed build: the agent under
    /// each of `roots` (see `MacMemory.agent`), the first one found.
    public static func check(roots: [Int32], procs: [MacMemory.Proc], installed: String,
                             exe: (Int32) -> String? = AgentBuild.exePath,
                             start: (Int32) -> Double? = Leftovers.startTime,
                             modified: (String) -> Double? = AgentBuild.modified) -> Behind? {
        for root in roots {
            guard let pid = MacMemory.agent(root: root, in: procs), let path = exe(pid) else { continue }
            let same = path == installed
            return behind(running: path, installed: installed,
                          started: same ? start(pid) : nil, modified: same ? modified(path) : nil)
        }
        return nil
    }
}
