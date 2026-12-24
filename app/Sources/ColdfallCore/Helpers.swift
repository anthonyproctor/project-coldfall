import Foundation

/// A desk's helper agents (Claude's subagents) and what each is doing.
///
/// When a desk hands work to a helper (the Agent tool), the helper's whole
/// run lands in a file of its own beside the conversation:
/// `~/.claude/projects/<folder>/<session>/subagents/agent-<id>.jsonl`, with
/// `agent-<id>.meta.json` saying what kind of helper it is and its task. The
/// desk itself only shows "running…" until the helper hands back, so a desk
/// could work for twenty minutes with nothing to see.
///
/// The desk's conversation is found from `~/.claude/sessions/<pid>.json`,
/// which Claude Code keeps for each running session with its id, folder and
/// name (a Coldfall desk's session is named after the desk). Files are only
/// listed and stat'ed on each pass; a helper's lines are read from where the
/// last pass stopped (LineTail), never whole.
public enum Helpers {

    public struct Helper: Equatable {
        public let id: String
        /// "general-purpose", "web-fetch", or the agent file's name.
        public var kind: String
        /// The task as the desk described it.
        public var task: String
        /// What it did, oldest first: a tool and what it was pointed at, or a line it wrote.
        public var steps: [String]
        /// When its file last changed.
        public var lastAt: Double
        /// It handed its report back, and hasn't been given more to do since.
        public var finished: Bool
        /// Every step it took, including early ones no longer in `steps`.
        public var total: Int

        public init(id: String, kind: String, task: String, steps: [String], lastAt: Double, finished: Bool, total: Int? = nil) {
            self.id = id; self.kind = kind; self.task = task; self.steps = steps; self.lastAt = lastAt; self.finished = finished
            self.total = total ?? steps.count
        }

        /// Still at it: not handed back, and wrote something in the last two minutes.
        public func working(now: Double) -> Bool { !finished && now - lastAt < 120 }
    }

    /// What a helper's lines worked out so far.
    struct Progress {
        var steps: [String] = []
        var finished = false
        var total = 0
    }

    /// The most steps kept for one helper; the earliest go first.
    public static let maxSteps = 300

    // MARK: finding the desk's conversation

    public static var sessionsRoot: String { NSString(string: "~/.claude/sessions").expandingTildeInPath }

    /// The live Claude session named `desk`: its id and folder. A record whose
    /// process has gone is skipped; of several, the most recently updated.
    public static func session(desk: String, root: String = sessionsRoot,
                               alive: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> (id: String, cwd: String)? {
        sessions(root: root, alive: alive)[desk]
    }

    /// Every live named session, by name, in one read of the folder.
    public static func sessions(root: String = sessionsRoot,
                                alive: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> [String: (id: String, cwd: String)] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [:] }
        var best: [String: (id: String, cwd: String, at: Double)] = [:]
        for f in files where f.hasSuffix(".json") {
            guard let d = FileManager.default.contents(atPath: (root as NSString).appendingPathComponent(f)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let name = o["name"] as? String,
                  let id = o["sessionId"] as? String, let cwd = o["cwd"] as? String,
                  let pid = (o["pid"] as? NSNumber)?.int32Value, alive(pid) else { continue }
            let at = (o["updatedAt"] as? NSNumber)?.doubleValue ?? 0
            if best[name] == nil || at > best[name]!.at { best[name] = (id, cwd, at) }
        }
        return best.mapValues { ($0.id, $0.cwd) }
    }

    /// Where that conversation's helpers write.
    public static func folder(session id: String, cwd: String, projects: String = Resume.claudeProjectsRoot) -> String {
        ((Resume.claudeProjectDir(for: cwd, root: projects) as NSString).appendingPathComponent(id) as NSString)
            .appendingPathComponent("subagents")
    }

    /// That conversation's own file.
    public static func transcript(session id: String, cwd: String, projects: String = Resume.claudeProjectsRoot) -> String {
        (Resume.claudeProjectDir(for: cwd, root: projects) as NSString).appendingPathComponent(id + ".jsonl")
    }

    // MARK: reading helpers

    /// What one line of a helper's file adds.
    static func add(_ line: Data, to p: inout Progress) {
        guard line.range(of: Data("\"assistant\"".utf8)) != nil,
              let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              o["type"] as? String == "assistant",
              let m = o["message"] as? [String: Any],
              let content = m["content"] as? [[String: Any]] else { return }
        let before = p.steps.count
        for c in content {
            switch c["type"] as? String {
            case "tool_use":
                let name = c["name"] as? String ?? "tool"
                if name == "SubagentHandback" { p.finished = true; p.steps.append("Handed its report back"); continue }
                // Back at its tools after handing back: sent on with more. A
                // closing remark alone isn't (one helper in twenty makes one).
                p.finished = false
                p.steps.append(Chat.tool(name, c["input"] as? [String: Any] ?? [:]))
            case "text":
                guard let s = c["text"] as? String,
                      let first = s.split(separator: "\n", omittingEmptySubsequences: true).first else { continue }
                let one = first.trimmingCharacters(in: .whitespaces)
                if !one.isEmpty { p.steps.append(one.count > 140 ? String(one.prefix(139)) + "…" : one) }
            default: break
            }
        }
        if m["stop_reason"] as? String == "end_turn" { p.finished = true }
        p.total += p.steps.count - before
        if p.steps.count > maxSteps { p.steps.removeFirst(p.steps.count - maxSteps) }
    }

    /// Follows one desk's helpers from pass to pass.
    public final class Reader {
        private let tail = LineTail<Progress>()
        private var meta: [String: (kind: String, task: String)] = [:]
        /// A long conversation can have hundreds of helpers' files: the ones
        /// last seen old are looked at again only when the folder changes (a
        /// new helper) or once a minute, not on every pass.
        private var recentFiles: Set<String> = []
        private var folderSeen: (path: String, modified: Double, at: Double)?
        public init() {}

        /// The helpers in `folder` whose files changed in the last `recent`
        /// seconds, those still working first, then the most recent; at most `limit`.
        public func read(folder: String, now: Double = Date().timeIntervalSince1970,
                         recent: Double = 900, limit: Int = 8) -> [Helper] {
            let fm = FileManager.default
            guard let dirMod = ((try? fm.attributesOfItem(atPath: folder))?[.modificationDate] as? Date)?.timeIntervalSince1970
            else { tail.keep([]); recentFiles = []; folderSeen = nil; return [] }
            let full = folderSeen.map { $0.path != folder || $0.modified != dirMod || now - $0.at >= 60 } ?? true
            let files: [String]
            if full {
                guard let all = try? fm.contentsOfDirectory(atPath: folder) else { tail.keep([]); return [] }
                files = all
                folderSeen = (folder, dirMod, now)
            } else {
                files = Array(recentFiles)
            }
            var seenRecent: Set<String> = []
            var out: [Helper] = []
            var live: Set<String> = []
            for f in files where f.hasPrefix("agent-") && f.hasSuffix(".jsonl") {
                let path = (folder as NSString).appendingPathComponent(f)
                guard let m = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                      now - m.timeIntervalSince1970 < recent else { continue }
                live.insert(path)
                seenRecent.insert(f)
                let id = String(f.dropFirst("agent-".count).dropLast(".jsonl".count))
                let info = meta[path] ?? Helpers.meta(path: (folder as NSString).appendingPathComponent("agent-\(id).meta.json"))
                meta[path] = info
                let p = tail.read(path, tag: "", fresh: { Progress() }) { line, p in Helpers.add(line, to: &p) } ?? Progress()
                out.append(Helper(id: id, kind: info.kind, task: info.task, steps: p.steps,
                                  lastAt: m.timeIntervalSince1970, finished: p.finished, total: p.total))
            }
            tail.keep(live)
            meta = meta.filter { live.contains($0.key) }
            recentFiles = seenRecent
            return Array(out.sorted {
                let a = $0.working(now: now), b = $1.working(now: now)
                return a != b ? a : $0.lastAt > $1.lastAt
            }.prefix(limit))
        }
    }

    static func meta(path: String) -> (kind: String, task: String) {
        let o = FileManager.default.contents(atPath: path)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return (o["agentType"] as? String ?? "helper", o["description"] as? String ?? "")
    }

    // MARK: words

    /// The pane header's button, or nil when there is nothing to show.
    public static func label(_ hs: [Helper], now: Double = Date().timeIntervalSince1970) -> String? {
        guard !hs.isEmpty else { return nil }
        let working = hs.filter { $0.working(now: now) }.count
        if working > 0 { return working == 1 ? "1 helper working" : "\(working) helpers working" }
        // Neither working nor done: in a long build, or stopped. Not "done".
        let quiet = hs.filter { !$0.finished }.count
        if quiet > 0 { return quiet == 1 ? "1 helper quiet" : "\(quiet) helpers quiet" }
        return hs.count == 1 ? "1 helper done" : "\(hs.count) helpers done"
    }

    /// A helper's state in a word or two.
    public static func state(_ h: Helper, now: Double = Date().timeIntervalSince1970) -> String {
        if h.finished { return "done" }
        if h.working(now: now) { return "working" }
        let m = Int((now - h.lastAt) / 60)
        return "quiet \(m)m"
    }
}
