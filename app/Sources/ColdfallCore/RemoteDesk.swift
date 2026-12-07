import Foundation

/// A desk whose agent runs on another machine (`host = "<ssh host>"` in
/// desks.toml), such as an always-on mini PC at home.
///
/// Coldfall connects to it with ssh and keeps the agent in tmux there, named
/// for the desk: closing the desk, quitting Coldfall or closing the laptop
/// only drops the connection, and opening the desk again, from anywhere,
/// attaches to the same running agent (`tmux new-session -A` attaches when
/// it exists and starts it when not, so there is never a second copy). A
/// host without tmux still works, without that: the agent then ends with the
/// connection.
///
/// On the host the desk's `command` (or its runtime's default) runs in its
/// `cwd`, through a login shell so the host's own PATH finds the CLI, with
/// CLAUDE_DESK set as Coldfall sets it locally. On the Mac a remote desk is
/// never held (tmux holds it), never looks for a conversation to resume (that
/// is on the host), and has no local folder.
public enum RemoteDesk {
    /// The tmux session a desk's agent lives in on its host.
    public static func session(_ desk: String) -> String {
        "cf-" + String(desk.map { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) ? $0 : "_" })
    }

    /// The command that runs `inner` for `desk` on `host`.
    public static func command(host: String, desk: String, cwd: String?, inner: String) -> String {
        let agent = "export CLAUDE_DESK=\(Shell.quote(desk)); exec \(inner)"
        let login = "exec \"$SHELL\" -lc \(Shell.quote(agent))"
        var remote = ""
        if let c = cwd, !c.isEmpty {
            // ~ stays for the host's shell to expand: the Mac's home isn't the host's.
            let dir = c == "~" ? "" : (c.hasPrefix("~/") ? "\"$HOME\"/" + Shell.quote(String(c.dropFirst(2))) : Shell.quote(c))
            remote += dir.isEmpty ? "cd; " : "cd \(dir) 2>/dev/null || cd; "
        }
        remote += "if command -v tmux >/dev/null 2>&1; then exec tmux new-session -A -s \(session(desk)) \(Shell.quote(login)); "
        remote += "else \(login); fi"
        return "ssh -t -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o ConnectTimeout=10 \(Shell.quote(host)) \(Shell.quote(remote))"
    }

    /// Where to ask whether `host` answers: its HostName and Port from
    /// ~/.ssh/config when it's an alias there, else the name itself, port 22.
    public static func address(_ host: String, sshConfig: String = NSString(string: "~/.ssh/config").expandingTildeInPath) -> (host: String, port: Int) {
        guard let text = try? String(contentsOfFile: sshConfig, encoding: .utf8) else { return (host, 22) }
        var inBlock = false, name: String?, port: Int?
        for raw in text.split(separator: "\n") {
            let parts = raw.trimmingCharacters(in: .whitespaces).split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased(), val = parts[1].trimmingCharacters(in: .whitespaces)
            if key == "host" || key == "match" {
                if inBlock { break }
                inBlock = key == "host" && val.split(separator: " ").contains { $0 == host }
            } else if inBlock {
                if key == "hostname", name == nil { name = val }
                if key == "port", port == nil { port = Int(val) }
            }
        }
        return (name ?? host, port ?? 22)
    }
}
