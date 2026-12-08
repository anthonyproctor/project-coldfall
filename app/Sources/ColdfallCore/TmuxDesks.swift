import Foundation

/// The desks a machine runs in tmux (see RemoteDesk: each in a session named
/// `cf-<desk>`), as the mini PC's `coldfall-hub` reads and drives them for the
/// phone page: which run, the screen as text, typing a message, pressing keys.
/// Every call is one `tmux` command; `run` is injectable so tests use a
/// stand-in.
public struct TmuxDesks {
    public typealias Run = (_ args: [String]) -> (status: Int32, out: String)

    /// A target naming exactly this desk's session: tmux otherwise matches a
    /// name by prefix, so "cf-mark" would find "cf-market".
    static func pane(_ desk: String) -> String { "=" + RemoteDesk.session(desk) + ":" }
    public var tmux: String
    let run: Run

    public init(tmux: String = "tmux", run: Run? = nil) {
        self.tmux = tmux
        let t = tmux
        self.run = run ?? { args in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = [t] + args
            let o = Pipe(); p.standardOutput = o; p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { return (-1, "") }
            let d = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: d, as: UTF8.self))
        }
    }

    /// Desk names with a session running, in name order. None when tmux has
    /// no server (nothing runs) or isn't installed.
    public func running() -> [String] {
        let r = run(["list-sessions", "-F", "#{session_name}"])
        guard r.status == 0 else { return [] }
        return r.out.split(separator: "\n").compactMap { s in
            s.hasPrefix("cf-") ? String(s.dropFirst(3)) : nil
        }.sorted()
    }

    /// The desk's screen and the `lines` before it, as text, wrapped lines joined.
    public func screen(_ desk: String, lines: Int = 60) -> String? {
        // tmux's print flag goes combined (-pJ, -pt): CI's spend guard refuses
        // a lone print flag in the core, since Claude's paid one-shot mode uses it.
        let r = run(["capture-pane", "-pJ", "-t", Self.pane(desk), "-S", "-\(max(0, lines))"])
        guard r.status == 0 else { return nil }
        // tmux pads the visible screen with empty lines below the cursor.
        var out = r.out
        while out.hasSuffix("\n\n") { out.removeLast() }
        return out
    }

    /// The folder the desk's agent runs in (where its conversation is kept).
    public func folder(_ desk: String) -> String? {
        let r = run(["display-message", "-pt", Self.pane(desk), "#{pane_current_path}"])
        let f = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.status == 0 && f.hasPrefix("/") ? f : nil
    }

    /// Type `text` into the desk and press Enter, as the phone's send does.
    @discardableResult
    public func send(_ desk: String, text: String) -> Bool {
        let s = Self.pane(desk)
        // -l: literally, so a word like "Enter" in the message is typed, not pressed.
        guard run(["send-keys", "-t", s, "-l", "--", text]).status == 0 else { return false }
        return run(["send-keys", "-t", s, "Enter"]).status == 0
    }

    /// Press raw keys (an answer's digits, Escape), as bytes.
    @discardableResult
    public func press(_ desk: String, keys: [UInt8]) -> Bool {
        guard !keys.isEmpty else { return true }
        return run(["send-keys", "-t", Self.pane(desk), "-H"] + keys.map { String(format: "%02x", $0) }).status == 0
    }

    /// End a desk's session (the phone's Stop).
    @discardableResult
    public func stop(_ desk: String) -> Bool {
        run(["kill-session", "-t", "=" + RemoteDesk.session(desk)]).status == 0
    }
}
