import Foundation

/// What Coldfall needs from a machine its remote desks run on (see
/// RemoteDesk), over the same ssh it starts them with: nothing listens on the
/// network, and the host needs only a shell, `tail` and, for the mirror,
/// `rsync`.
///
/// - Signals: the done hook (DoneSignal's own script, which is plain sh) is
///   installed on the host, writes the host's signals.log as it does here,
///   and Coldfall follows that file with `tail -F` over a long-lived ssh,
///   so a remote desk turns green or orange on its agent's word.
/// - Mirror: the host's Claude transcripts for the folders remote desks use
///   are copied into ~/.local/share/coldfall/remote/<host>/, appending only
///   what grew, so the phone's chat view and the usage numbers can read
///   them like local ones.
public enum RemoteHelper {
    /// The ssh program. Tests point it at a stand-in.
    public static var ssh = "/usr/bin/ssh"
    public static var rsync = "/usr/bin/rsync"

    /// Options for connections nobody types into: never ask for a password
    /// (a prompt nobody sees would hang it), give up on a dead host.
    public static let batch = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
                               "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=4"]

    /// The host's signals.log, followed from its end.
    public static let followSignals =
        #"f="$HOME/.local/share/coldfall/signals.log"; mkdir -p "${f%/*}"; touch "$f"; exec tail -n 0 -F "$f""#

    public static func followArgs(host: String) -> [String] { batch + [host, followSignals] }

    /// Splits what arrives in chunks into whole lines.
    public struct Lines {
        var rest = Data()
        public init() {}
        public mutating func add(_ d: Data) -> [String] {
            rest.append(d)
            guard let last = rest.lastIndex(of: 10) else { return [] }
            let whole = rest[rest.startIndex...last]
            rest = Data(rest[rest.index(after: last)...])
            return String(decoding: whole, as: UTF8.self).split(separator: "\n").map(String.init)
        }
    }

    // MARK: - setting a host up

    /// Runs `args` (after the ssh program) with `input` on stdin; returns the
    /// exit status and stdout.
    public typealias Run = (_ args: [String], _ input: Data?) -> (status: Int32, out: Data)

    public static func run(_ args: [String], _ input: Data?) -> (status: Int32, out: Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ssh)
        p.arguments = args
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = input == nil ? FileHandle.nullDevice : inp
        do { try p.run() } catch { return (-1, Data()) }
        if let input { inp.fileHandleForWriting.write(input); try? inp.fileHandleForWriting.close() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }

    /// Install the done hook on `host` for Claude Code: the script in the
    /// host's ~/.config/coldfall, and its entries added to the host's
    /// ~/.claude/settings.json (kept as .bak-coldfall first, every other hook
    /// left alone). One line per step, for the person.
    public static func setup(host: String, run: Run = RemoteHelper.run) -> [String] {
        var log: [String] = []
        let home = run(batch + [host, #"printf '%s' "$HOME""#], nil)
        guard home.status == 0, let h = String(data: home.out, encoding: .utf8), h.hasPrefix("/") else {
            return ["Couldn't reach \(host) over ssh without a password. Check `ssh \(host)` works from Terminal with a key."]
        }
        let script = h + "/.config/coldfall/done-hook.sh"
        let put = run(batch + [host, #"mkdir -p "$HOME/.config/coldfall" && cat > "$HOME/.config/coldfall/done-hook.sh" && chmod 755 "$HOME/.config/coldfall/done-hook.sh""#],
                      Data(DoneSignal.script.utf8))
        guard put.status == 0 else { return log + ["Couldn't write the hook script on \(host)."] }
        log.append("Wrote \(script) on \(host).")
        let got = run(batch + [host, #"cat "$HOME/.claude/settings.json" 2>/dev/null || true"#], nil)
        guard got.status == 0 else { return log + ["Couldn't read Claude's settings on \(host)."] }
        let json: [String: Any]
        if got.out.isEmpty || String(decoding: got.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            json = [:]
        } else if let j = (try? JSONSerialization.jsonObject(with: got.out)) as? [String: Any] {
            json = j
        } else {
            return log + ["Left Claude's settings on \(host) alone: they aren't valid JSON."]
        }
        guard let next = DoneSignal.adding(to: json, events: DoneSignal.claudeEvents, script: script) else {
            return log + ["The hook was already on in Claude's settings on \(host)."]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: next, options: [.prettyPrinted, .sortedKeys]) else {
            return log + ["Couldn't write Claude's settings for \(host)."]
        }
        let write = run(batch + [host, #"d="$HOME/.claude"; mkdir -p "$d"; [ -f "$d/settings.json" ] && cp "$d/settings.json" "$d/settings.json.bak-coldfall"; cat > "$d/settings.json.cf-new" && mv "$d/settings.json.cf-new" "$d/settings.json""#], data)
        guard write.status == 0 else { return log + ["Couldn't write Claude's settings on \(host)."] }
        log.append("Turned the done hook on in Claude's settings on \(host) (the old file is settings.json.bak-coldfall). Desks there pick it up when they next start.")
        return log
    }

    // MARK: - the hub (coldfall-hub, the phone page there)

    /// Give `host`'s hub this Mac's phone page (address and key) in its
    /// hub.json, written owner-only, restart it, and return the link to open
    /// on the phone. Lines for the person; the link last, when there is one.
    public static func hubSetup(host: String, machine: String, macURL: String, macToken: String, push: Bool,
                                run: Run = RemoteHelper.run) -> [String] {
        let cfg: [String: Any] = ["machine": machine, "push": push, "mac": ["url": macURL, "token": macToken, "label": "Mac"]]
        guard let data = try? JSONSerialization.data(withJSONObject: cfg, options: [.prettyPrinted, .sortedKeys]) else { return ["Couldn't write the hub's settings."] }
        let put = run(batch + [host, #"umask 077; d="$HOME/.config/coldfall"; mkdir -p "$d" && cat > "$d/hub.json.cf-new" && mv "$d/hub.json.cf-new" "$d/hub.json""#], data)
        guard put.status == 0 else { return ["Couldn't reach \(host) over ssh without a password, or couldn't write its hub.json."] }
        var log = ["Gave \(host)'s hub this Mac's phone page (\(macURL))\(push ? ", with notifications on" : "")."]
        _ = run(batch + [host, "systemctl --user restart coldfall-hub 2>/dev/null || true"], nil)
        let got = run(batch + [host, #"sleep 2; t=$(cat "$HOME/.config/coldfall/inbox-token" 2>/dev/null); ip=$(tailscale ip -4 2>/dev/null | head -n 1); printf '%s %s' "$ip" "$t""#], nil)
        let parts = String(decoding: got.out, as: UTF8.self).split(separator: " ").map(String.init)
        guard got.status == 0, parts.count == 2, parts[1].count >= 32 else {
            return log + ["The hub isn't running there yet: run scripts/hub-install.sh on \(host), then this again."]
        }
        log.append("On the phone, open this once (it signs the phone in), then Add to Home Screen:")
        log.append("http://\(parts[0]):\(Inbox.defaultPort)/?t=\(parts[1])")
        return log
    }

    // MARK: - the transcript mirror

    /// Where a host's mirrored Claude projects live on this Mac.
    public static func mirrorRoot(host: String, data: String = NSString(string: "~/.local/share/coldfall/remote").expandingTildeInPath) -> String {
        (data as NSString).appendingPathComponent(DoneSignal.fileName(host) + "/claude-projects")
    }

    /// Every host's mirror on this Mac that exists, for the usage numbers.
    public static func mirrorRoots(data: String = NSString(string: "~/.local/share/coldfall/remote").expandingTildeInPath) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: data)) ?? []).sorted()
            .map { (data as NSString).appendingPathComponent($0 + "/claude-projects") }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// Claude Code's folder name for a working folder (see Resume).
    public static func projectFolder(_ cwd: String) -> String {
        (Resume.claudeProjectDir(for: cwd, root: "/") as NSString).lastPathComponent
    }

    /// A remote desk's folder, absolute on its host: `~` is the host's home.
    public static func absolute(_ cwd: String, home: String) -> String {
        cwd == "~" ? home : (cwd.hasPrefix("~/") ? home + String(cwd.dropFirst(1)) : cwd)
    }

    /// rsync arguments copying the host's transcripts for `folders` (the
    /// remote desks' working folders, absolute on the host) into `dest`,
    /// appending what grew. Only .jsonl files, and no deletes: a transcript
    /// the host drops stays readable here. `--append`, not `--append-verify`:
    /// the Mac's own rsync (openrsync) has only the first, and transcripts
    /// only ever grow.
    public static func mirrorArgs(host: String, home: String, folders: [String], dest: String) -> [String] {
        let sshCmd = ([ssh] + batch).joined(separator: " ")
        var args = ["-a", "--append", "--include=*/", "--include=*.jsonl", "--exclude=*", "-e", sshCmd]
        let names = Set(folders.map { projectFolder(absolute($0, home: home)) }).sorted()
        args += names.map { "\(host):\(home)/.claude/projects/\($0)" }
        args.append(dest + "/")
        return args
    }
}
