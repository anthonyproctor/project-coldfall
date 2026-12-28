import Foundation

public struct BridgeError: Error {
    public let message: String
    public init(message: String) { self.message = message }
}

/// Cross-vendor handoff — a MAILBOX, not a protocol.
///
/// Two agents from different companies pass work back and forth through an
/// append-only markdown thread. A wire protocol is the obvious design and the
/// wrong one here:
///
///   * Vendor-agnostic. Anything with a headless mode can join. No adapter, no
///     SDK, no version coupling to anybody's release train.
///   * The thread IS the context. Each headless invocation starts with no
///     memory, so the file carries the conversation. This is why it APPENDS:
///     replacing the thread once destroyed a long exchange by overwriting it
///     with an answer from a session that had never read it.
///   * Inspectable. The exchange is a file you can read, diff, and keep.
///   * The responder is READ-ONLY, enforced by the vendor's own flag, so a
///     second opinion can never quietly edit your workspace.
///
/// Credit where due: this pattern comes from a working hand-rolled setup
/// (`ask-claude.sh` driving a pair of markdown files). Coldfall generalises it
/// to arbitrary runtime pairs and ships it built in, so a new user needs
/// nothing but the CLIs they already have.
public enum Bridge {

    public struct Runtime {
        public var name: String
        /// The CLI's name, looked for on PATH; or a whole path, used as it is
        /// (see `Bridge.locate`).
        public var bin: String
        /// argv for a headless, read-only answer. `out` is a file the runtime
        /// may write its FINAL message to; without it some CLIs return their
        /// entire working transcript, which buries the answer.
        public let argv: (String, String?) -> [String]
        /// Whether read-only is ENFORCED by a vendor flag or merely requested in
        /// the prompt. Shown in the UI; never overstated.
        public let readOnlyEnforced: Bool
        /// True if the CLI can write just its final message to a file.
        public let hasFinalMessageFlag: Bool
        /// Runs entirely on this machine. The important consequence is that
        /// nothing in the thread, and nothing the responder reads, leaves the
        /// host — which is the honest answer to a workspace holding anything
        /// you would not hand to a vendor.
        public let isLocal: Bool
        /// Set for the process, e.g. CLAUDE_CONFIG_DIR for another account.
        public var env: [String: String] = [:]
    }

    public static let known: [Runtime] = [
        Runtime(name: "claude", bin: "claude",
                argv: { p, _ in ["-p", p, "--permission-mode", "plan"] },
                readOnlyEnforced: true, hasFinalMessageFlag: false, isLocal: false),
        // `-o` keeps the answer out of the transcript spew. Without it a single
        // review returned 46KB of grep output with the answer buried at the end.
        Runtime(name: "codex", bin: "codex",
                argv: { p, out in
                    var a = ["exec", "--sandbox", "read-only"]
                    if let out { a += ["-o", out] }
                    a.append(p); return a
                },
                readOnlyEnforced: true, hasFinalMessageFlag: true, isLocal: false),
        // Google's CLI for its AI Pro and Ultra plans, which replaced Gemini
        // CLI sign-in for personal accounts in June 2026.
        // Plan mode asks it not to change anything; nothing documents that as
        // enforced, so the panel doesn't claim it. The timeout is there
        // because print mode has been reported to hang without a terminal.
        Runtime(name: "antigravity", bin: "agy",
                argv: { p, _ in ["-p", p, "--mode", "plan", "--print-timeout", "10m"] }, readOnlyEnforced: false, hasFinalMessageFlag: false, isLocal: false),
        Runtime(name: "copilot", bin: "copilot",
                argv: { p, _ in ["-p", p] }, readOnlyEnforced: false, hasFinalMessageFlag: false, isLocal: false),
        // grok has a headless -p but no sandbox flag, so read-only can only be
        // asked for in the prompt. The panel says so rather than implying more.
        Runtime(name: "grok", bin: "grok",
                argv: { p, _ in ["-p", p] }, readOnlyEnforced: false, hasFinalMessageFlag: false, isLocal: false),
        // Local. Nothing leaves the machine, which makes it the right responder
        // for a workspace you would not expose to a hosted vendor. The model is
        // taken from the desk's `model` field, defaulting to whatever ollama has.
        Runtime(name: "ollama", bin: "ollama",
                argv: { p, _ in ["run", ProcessInfo.processInfo.environment["COLDFALL_OLLAMA_MODEL"] ?? "llama3", p] },
                readOnlyEnforced: false, hasFinalMessageFlag: false, isLocal: true),
    ]

    /// What can answer: every installed runtime, and Claude once more for
    /// each other account desks use, so one plan can ask another.
    public static func available(accounts: [ClaudeAccount] = ClaudeAccount.known()) -> [Runtime] {
        let installed = known.filter { DeskConfig.which($0.bin) != nil }
        return installed + (installed.first { $0.name == "claude" }.map { claude in
            accounts.map { account(claude, $0) } } ?? [])
    }
    public static func runtime(named n: String, accounts: [ClaudeAccount] = []) -> Runtime? {
        if let r = known.first(where: { $0.name == n }) { return r }
        guard let a = accounts.first(where: { $0.vendor == n }),
              let claude = known.first(where: { $0.name == "claude" }) else { return nil }
        return account(claude, a)
    }
    /// Claude, on another account.
    static func account(_ claude: Runtime, _ a: ClaudeAccount) -> Runtime {
        var r = claude
        r.name = a.vendor
        r.env = ["CLAUDE_CONFIG_DIR": a.path()]
        return r
    }

    /// What a runtime is told when no flag of its vendor's stops it writing.
    /// One sentence, in one place: agent mail had it and fan out didn't, so
    /// fan out started several of these agents in real project folders with
    /// nothing asking them to leave the files alone (to 0.3.94).
    public static let readOnlyAsk = "Do not edit, delete, commit, push, or make any external change. Answer only."

    /// That sentence as a paragraph for a prompt, or nothing when the vendor
    /// enforces read-only itself. Every prompt Coldfall sends goes through this.
    public static func readOnlyParagraph(enforced: Bool) -> String {
        enforced ? "" : "\n\n" + readOnlyAsk
    }

    /// What can be promised about a runtime writing, in the words the panels
    /// show. Never overstated: asked for is not enforced.
    public static func readOnlyNote(_ rt: Runtime) -> String {
        rt.isLocal ? "local — nothing leaves this machine"
            : (rt.readOnlyEnforced ? "cannot write"
                                   : "read-only asked for in the prompt only, not enforced")
    }

    /// Wraps the thread so the responder knows it is reviewing, not driving.
    public static func framePrompt(thread: String, ask: String, enforced: Bool) -> String {
        var p = """
        You are taking part in an agent-to-agent review. Another AI agent is asking you \
        to look at something in this workspace and answer.

        Be precise. Challenge claims that are not supported. Cite file paths and line \
        numbers. If you disagree with the other agent, say so plainly and say why.
        """
        p += readOnlyParagraph(enforced: enforced)
        if !thread.isEmpty {
            p += "\n\nTHREAD SO FAR (oldest first):\n\n\(thread)"
        }
        p += "\n\nLATEST MESSAGE, answer this:\n\n\(ask)"
        return p
    }
}

// MARK: - one headless run

extension Bridge {

    /// Why a run has no answer.
    public struct Failure: Error, Equatable {
        /// One line of Coldfall's own, with no full stop: "claude failed (exit status 1)".
        public let why: String
        /// What the CLI printed about it: stderr, or stdout when stderr was
        /// empty and the exit status said the text there was no answer. The
        /// end of it, if it was long.
        public let said: String
        /// What it had written where an answer goes (its final message, or
        /// stdout) before it failed. Kept for the person to read, never as
        /// the answer.
        public let wrote: String

        public init(why: String, said: String = "", wrote: String = "") {
            self.why = why; self.said = Failure.end(of: said, 2000); self.wrote = Failure.end(of: wrote, 4000)
        }

        /// One line, for a status line or an alert: why, and the CLI's last word on it.
        public var line: String {
            let last = said.split(separator: "\n")
                .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return last.isEmpty ? why : "\(why): \(last.count > 240 ? String(last.prefix(240)) + "…" : last)"
        }

        /// The whole of it, for the thread (see `Mailbox.note`).
        public var note: String {
            var n = "\(why). This is a note from Coldfall, not an answer, and it is never sent to an agent."
            if !said.isEmpty { n += "\n\nWhat it printed:\n\n\(said)" }
            if !wrote.isEmpty { n += "\n\nWhat it had written, which was not kept as its answer:\n\n\(wrote)" }
            return n
        }

        /// Every line ending as "\n". To Swift "\r\n" is one character that
        /// isn't "\n", so splitting on "\n" left such output as one line.
        static func lines(_ text: String) -> String {
            text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }

        static func end(of text: String, _ max: Int) -> String {
            let t = Failure.lines(text).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.count > max ? "…" + t.suffix(max) : t
        }
    }

    /// What a finished run amounts to: its answer, or why there is none.
    ///
    /// The answer is the final-message file when the CLI wrote one, and stdout
    /// otherwise. Stderr is never an answer. So:
    ///
    /// - stopped (timed out, cancelled, ended by a signal): a failure;
    /// - a non-zero exit: a failure, even with text where the answer goes. A
    ///   CLI that prints "not signed in" to stdout and exits 1 has not answered,
    ///   and half an answer before an error can't be told from a whole one;
    /// - exit 0 with nothing where the answer goes: a failure too, with stderr
    ///   as the reason. `agy -p` does exactly this when a tool needs a
    ///   permission nobody is there to give.
    public static func outcome(of name: String, status: Int32, signalled: Bool = false,
                               timedOutAfter: TimeInterval? = nil, cancelled: Bool = false,
                               finalMessage: String? = nil, stdout: String, stderr: String) -> Result<String, Failure> {
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let answer = finalMessage.flatMap { blank($0) ? nil : $0 } ?? stdout
        if cancelled {
            return .failure(Failure(why: "\(name) was stopped: the run was cancelled"))
        }
        if let t = timedOutAfter {
            let span = t < 60 ? (Int(t) == 1 ? "1 second" : "\(Int(t)) seconds")
                              : (Int(t / 60) == 1 ? "a minute" : "\(Int(t / 60)) minutes")
            return .failure(Failure(why: "\(name) had not answered after \(span) and was stopped", said: stderr, wrote: answer))
        }
        if signalled {
            return .failure(Failure(why: "\(name) was stopped before it finished (signal \(status))", said: stderr, wrote: answer))
        }
        if status != 0 {
            // With nothing on stderr, stdout is where it said what went wrong.
            return .failure(blank(stderr) ? Failure(why: "\(name) failed (exit status \(status))", said: answer)
                                          : Failure(why: "\(name) failed (exit status \(status))", said: stderr, wrote: answer))
        }
        if blank(answer) {
            return .failure(Failure(why: "\(name) gave no answer", said: stderr))
        }
        return .success(answer)
    }

    /// Where a runtime's CLI is, or nil when it isn't installed. A `bin` that
    /// is already a path is used as it is and never looked for: the tests give
    /// their stand-ins that way, so no test can find the real CLI through PATH
    /// and spend somebody's tokens.
    public static func locate(_ rt: Runtime) -> String? {
        guard rt.bin.hasPrefix("/") else { return DeskConfig.which(rt.bin) }
        return FileManager.default.isExecutableFile(atPath: rt.bin) ? rt.bin : nil
    }

    /// One headless run of `rt`, waited for: what agent mail and fan out both
    /// do. Blocks until it ends or `timeout` passes, so never on the main thread.
    ///
    /// `register` gets the process once it has started (fan out keeps it, to
    /// stop it); `cancelled` is asked when it has ended, since a CLI that is
    /// told to stop may exit 0 with half an answer.
    static func run(_ rt: Runtime, bin: String, prompt: String, cwd: String, timeout: TimeInterval,
                    register: ((Process) -> Void)? = nil,
                    cancelled: () -> Bool = { false }) -> Result<String, Failure> {
        // The file is ours, so it goes when the run does, however that went.
        // It used to stay behind unless the answer was read from it.
        let finalFile = rt.hasFinalMessageFlag
            ? NSTemporaryDirectory() + "coldfall-reply-\(UUID().uuidString).txt" : nil
        defer { if let f = finalFile { try? FileManager.default.removeItem(atPath: f) } }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = rt.argv(prompt, finalFile)
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        // A nested agent session refuses to start; clear the marker.
        var env = ProcessInfo.processInfo.environment
        env["CLAUDECODE"] = ""; env["CLAUDE_CODE_ENTRYPOINT"] = ""
        env.merge(rt.env) { $1 }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return .failure(Failure(why: "could not start \(rt.bin)", said: error.localizedDescription))
        }
        register?(p)

        // Both pipes drained at once (a deadlock otherwise: it hung a live
        // run for sixteen minutes), with an upper bound, because a run with
        // no ceiling hangs unreported.
        let (d, e, timedOut) = Subprocess.drain(p, out: out, err: err, timeout: timeout)
        return outcome(of: rt.name,
                       // A process that had to be ended may not have a status to read yet.
                       status: timedOut ? 0 : p.terminationStatus,
                       signalled: !timedOut && p.terminationReason == .uncaughtSignal,
                       timedOutAfter: timedOut ? timeout : nil,
                       cancelled: cancelled(),
                       finalMessage: finalFile.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) },
                       stdout: String(decoding: d, as: UTF8.self),
                       stderr: String(decoding: e, as: UTF8.self))
    }
}

/// One append-only thread between two runtimes.
public struct Mailbox {
    public var dir: String
    /// A `runner =` line from an older bridge.toml. Never used: the handoff
    /// is always the built-in one. Kept only so Settings can say so.
    public var runner: String?
    /// The directory the RESPONDER runs in. This is a privacy boundary, not a
    /// convenience: read-only blocks writes, not reads, so the other vendor can
    /// read every file under this path. Defaults to the desk's own cwd; set
    /// `scope` in bridge.toml to narrow it.
    public var scope: String?
    public var legacyOutbound: String?
    public var legacyInbound: String?

    /// A mailbox in a folder of your choosing (a test's, a picture's).
    public init(dir: String, runner: String? = nil, scope: String? = nil,
                legacyOutbound: String? = nil, legacyInbound: String? = nil) {
        self.dir = dir; self.runner = runner; self.scope = scope
        self.legacyOutbound = legacyOutbound; self.legacyInbound = legacyInbound
    }

    public static let configPath = NSString(string: "~/.config/coldfall/bridge.toml").expandingTildeInPath
    public static let defaultDir = NSString(string: "~/.local/share/coldfall/mail").expandingTildeInPath

    /// Always returns a usable mailbox. No config means the built-in one.
    public static func load() -> Mailbox {
        // COLDFALL_MAIL_DIR: a mailbox somewhere else, for pictures of
        // made-up threads.
        if let d = ProcessInfo.processInfo.environment["COLDFALL_MAIL_DIR"] { return Mailbox(dir: d) }
        guard let text = try? String(contentsOfFile: configPath, encoding: .utf8) else {
            return Mailbox(dir: defaultDir)
        }
        var kv: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            var line = String(raw)
            line = TomlText.stripComment(line)
            guard let eq = line.firstIndex(of: "=") else { continue }
            kv[String(line[line.startIndex..<eq]).trimmingCharacters(in: .whitespaces)] =
                String(line[line.index(after: eq)...])
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return Mailbox(dir: NSString(string: kv["dir"] ?? defaultDir).expandingTildeInPath,
                       runner: kv["runner"],
                       scope: kv["scope"].map { NSString(string: $0).expandingTildeInPath },
                       legacyOutbound: kv["outbound"],
                       legacyInbound: kv["inbound"])
    }


    public func threadPath(_ a: String, _ b: String) -> String {
        if let o = legacyInbound { return (dir as NSString).appendingPathComponent(o) }
        let pair = [a, b].sorted().joined(separator: "-")
        return (dir as NSString).appendingPathComponent("thread-\(pair).md")
    }

    public func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    /// Append, never replace.
    public func append(_ text: String, who: String, to path: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm zzz"
        let block = "\n\n---\n\n## \(who) · \(f.string(from: Date()))\n\n\(text)\n"
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile(); fh.write(block.data(using: .utf8)!); fh.closeFile()
        } else {
            try? block.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// Whose heading a note from Coldfall itself goes under: a run that
    /// failed, and what its CLI printed. Not a desk's name, not a runtime's.
    public static let noteWho = "Note from Coldfall"

    /// A note of Coldfall's own in a thread, for the person reading it. Every
    /// line of it is quoted, so nothing a CLI printed can look like the start
    /// of the next message and `context` can tell where the note ends.
    public func note(_ text: String, to path: String) {
        let quoted = Bridge.Failure.lines(text).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
        append(quoted, who: Mailbox.noteWho, to: path)
    }

    /// A thread as a responder is given it: everything but Coldfall's notes.
    public static func context(_ thread: String) -> String {
        let open = "\n\n---\n\n## \(noteWho) · "
        var out = "", rest = Substring(thread)
        while let at = rest.range(of: open) {
            out += rest[..<at.lowerBound]
            // The heading line, a blank line, then the quoted lines.
            var end = rest[at.upperBound...].range(of: "\n\n").map(\.upperBound) ?? rest.endIndex
            while end < rest.endIndex, rest[end] == ">" {
                end = rest[end...].firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex
            }
            rest = rest[end...]
        }
        return out + rest
    }

    /// Where the responder will actually be able to read.
    public func effectiveScope(deskCwd: String) -> String { scope ?? deskCwd }

    /// Ask `to` to answer, with the whole thread as context. Appends the reply.
    ///
    /// A run that failed (a non-zero exit, a timeout, or nothing where the
    /// answer should be, whatever the exit status) is a `.failure`, and what
    /// the CLI printed about it goes in the thread as a note from Coldfall. It
    /// used to be appended under the vendor's name and returned as a success,
    /// so "not signed in" read as the agent's reply and went along as context
    /// with every later question (to 0.3.94).
    public func ask(from: String, to rt: Bridge.Runtime, message: String, cwd deskCwd: String,
             timeout: TimeInterval = Fanout.sliceTimeout,
             completion: @escaping (Result<String, BridgeError>) -> Void) {
        let cwd = effectiveScope(deskCwd: deskCwd)
        let path = threadPath(from, rt.name)
        append(message, who: from, to: path)
        // Coldfall's own notes about runs that failed stay out of what the
        // responder is told: an error is not part of the conversation.
        let prompt = Bridge.framePrompt(thread: Mailbox.context(read(path)), ask: message,
                                        enforced: rt.readOnlyEnforced)

        guard let bin = Bridge.locate(rt) else {
            completion(.failure(BridgeError(message: "\(rt.bin) is not on PATH"))); return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            switch Bridge.run(rt, bin: bin, prompt: prompt, cwd: cwd, timeout: timeout) {
            case .success(let reply):
                self.append(reply, who: rt.name, to: path)
                DispatchQueue.main.async { completion(.success(reply)) }
            case .failure(let f):
                // Never under the vendor's heading: it did not say this.
                self.note(f.note, to: path)
                DispatchQueue.main.async { completion(.failure(BridgeError(message: f.line))) }
            }
        }
    }
}
