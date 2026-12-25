import Foundation

/// Whether a Claude Code setup still does what it was set up to do.
///
/// Claude Code ships most days, and a setup goes stale without a word: on
/// 2026-12-21 a new Opus arrived and the conversation limit saved for the old
/// one didn't carry over; for a month before that, four in five summaries
/// that lost details had come from desks merely left alone for an hour. Both
/// were in the release notes, which nobody reads daily.
///
/// So, when asked to (Settings, Agents), Coldfall looks when Claude Code
/// updates and once a day: at the settings files, the hooks they name, the
/// memory index, this week's summaries, and the release notes Claude Code
/// already keeps on this Mac. It runs no agent, costs no tokens, sends
/// nothing anywhere and changes nothing. What it finds goes on one card.
public enum SetupCheck {

    public struct Finding: Codable, Equatable {
        /// The same problem has the same id, so Dismiss holds.
        public let id: String
        public let title: String
        public let why: String
        /// What would settle it, for you or for a desk.
        public let fix: String
        public let source: String
        public init(id: String, title: String, why: String, fix: String, source: String) {
            self.id = id; self.title = title; self.why = why; self.fix = fix; self.source = source
        }
    }

    /// Kept in ui.json.
    public struct State: Codable, Equatable {
        public var on = false
        /// The Claude Code version last looked at, and when.
        public var version: String?
        public var at: Double?
        /// Release notes up to here have been dealt with.
        public var notesFrom: String?
        public var findings: [Finding] = []
        /// Finding id to when it was dismissed.
        public var dismissed: [String: Double] = [:]
        public init() {}

        /// Time to look: Claude Code updated, or a day has passed.
        public func due(version now: String?, at time: Double) -> Bool {
            guard on else { return false }
            guard let at, at <= time else { return true }
            return time - at >= SetupCheck.every || (now != nil && now != version)
        }

        /// What the card shows, a few at a time.
        public func shown(now: Double) -> [Finding] {
            guard on else { return [] }
            return Array(findings.filter { f in dismissed[f.id].map { now - $0 >= SetupCheck.quiet } ?? true }.prefix(SetupCheck.most))
        }

        /// Take a pass's result in.
        public mutating func take(_ r: Result, version: String?, now: Double) {
            // With no desk running nothing was learned about conversations:
            // what was known stands, and it looks again in a few minutes.
            let known = r.noDesks ? findings.filter { $0.id == "idle" || $0.id.hasPrefix("carry:") } : []
            findings = known + r.findings
            self.version = version ?? self.version
            at = r.noDesks ? now - SetupCheck.every + 600 : now
            // Notes with nothing in them for this setup are dealt with.
            if !r.findings.contains(where: { $0.id.hasPrefix("notes:") }), let t = r.notesThrough { notesFrom = t }
            dismissed = dismissed.filter { now - $0.value < SetupCheck.quiet }
        }

        /// Dismiss these findings (the ones on the card, not any found since).
        public mutating func dismiss(_ ids: [String], now: Double) {
            for id in ids {
                dismissed[id] = now
                if id.hasPrefix("notes:") { notesFrom = String(id.dropFirst(6)) }
            }
            findings.removeAll { ids.contains($0.id) }
        }
    }

    public struct Result: Equatable {
        public var findings: [Finding] = []
        /// The newest version the release notes on this Mac cover.
        public var notesThrough: String?
        /// No Claude desk was running, so there were no conversations to look at.
        public var noDesks = false
        public init() {}
    }

    public static let every: TimeInterval = 86_400
    /// How long a dismissed finding keeps away.
    public static let quiet: TimeInterval = 90 * 86_400
    /// On the card at once.
    public static let most = 3
    /// The card's name, where a desk's would be.
    public static let card = "Claude setup"

    static let reference = "https://code.claude.com/docs/en/settings-reference"

    // MARK: - models

    /// "claude-opus-5-6" as its family and version. A date on the end isn't
    /// part of the version.
    static func model(_ id: String) -> (family: String, version: [Int])? {
        let bare = id.split(separator: "[").first.map(String.init) ?? id
        let p = bare.split(separator: "-").map(String.init)
        guard p.count >= 3, p[0] == "claude", Int(p[1]) == nil else { return nil }
        let v = p.dropFirst(2).prefix { Int($0) != nil && $0.count < 4 }.compactMap { Int($0) }
        return v.isEmpty ? nil : (p[1], v)
    }

    static func modelName(_ id: String) -> String {
        guard let m = model(id) else { return id }
        return m.family.capitalized + " " + m.version.map(String.init).joined(separator: ".")
    }

    /// Something saved for an older model that the one in use doesn't have.
    /// `user` is ~/.claude/settings.json, `others` the folders' own files.
    public static func carried(inUse: Set<String>, user: [String: Any], others: [[String: Any]]) -> [Finding] {
        let all = [user] + others
        func saved(_ s: [String: Any], _ m: String, _ key: String) -> Any? {
            ((s["modelSettings"] as? [String: Any])?[m] as? [String: Any])?[key]
        }
        var out: [Finding] = []
        for id in inUse.sorted() {
            guard let now = model(id) else { continue }
            let canon = "claude-\(now.family)-" + now.version.map(String.init).joined(separator: "-")
            for (key, words) in [("autoCompactWindow", "conversation limit"), ("effortLevel", "effort level")] {
                if all.contains(where: { saved($0, canon, key) != nil }) { continue }
                // One value for every model. In your own file Claude Code
                // ignores that for effort on current models.
                if (key == "effortLevel" ? others : all).contains(where: { $0[key] != nil }) { continue }
                let env = key == "effortLevel" ? "CLAUDE_CODE_EFFORT_LEVEL" : "CLAUDE_CODE_AUTO_COMPACT_WINDOW"
                if all.contains(where: { ($0["env"] as? [String: Any])?[env] != nil }) { continue }
                let older = ((user["modelSettings"] as? [String: Any]) ?? [:]).keys.compactMap { k -> (String, [Int])? in
                    guard let m = model(k), m.family == now.family, m.version.lexicographicallyPrecedes(now.version),
                          let v = saved(user, k, key), "\(v)" != "auto" else { return nil }
                    return (k, m.version)
                }.max { $0.1.lexicographicallyPrecedes($1.1) }
                guard let older, let v = saved(user, older.0, key) else { continue }
                let value = (v as? Int).map(tokens) ?? "\(v)"
                out.append(Finding(
                    id: "carry:\(canon):\(key)",
                    title: "Your \(words) didn't move to \(modelName(canon))",
                    why: "You saved \(value) for \(modelName(older.0)). \(modelName(canon)) is what your desks run now, and it is on the default instead.",
                    fix: "In ~/.claude/settings.json, set modelSettings.\(canon).\(key) to \(v), or run "
                        + (key == "effortLevel" ? "/effort \(v)" : "/autocompact \(value)") + " in a desk on that model.",
                    source: reference + "#modelsettings"))
            }
        }
        return out
    }

    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 && n % 1_000_000 == 0 ? "\(n / 1_000_000)M" : n >= 1000 && n % 1000 == 0 ? "\(n / 1000)K" : "\(n)"
    }

    // MARK: - hooks

    /// Scripts a hook runs that aren't there. Hooks often end in "|| true",
    /// so a missing one fails without a word.
    public static func missingScripts(_ settings: [String: Any], project: String?, home: String,
                               exists: (String) -> Bool) -> [(event: String, path: String)] {
        var out: [(String, String)] = []
        for (event, groups) in (settings["hooks"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            for g in groups as? [[String: Any]] ?? [] {
                for h in g["hooks"] as? [[String: Any]] ?? [] {
                    guard let c = h["command"] as? String else { continue }
                    // It looks for the file itself, so a missing one is expected.
                    if ["-f ", "-x ", "-e ", "-s ", "-r ", "command -v"].contains(where: c.contains) { continue }
                    for word in c.split(whereSeparator: { " \t\n;&|\"'=()<>`".contains($0) }) {
                        var p = String(word)
                        for (a, b) in [("${CLAUDE_PROJECT_DIR}", project), ("$CLAUDE_PROJECT_DIR", project), ("${HOME}", home), ("$HOME", home)] {
                            if p.hasPrefix(a), let b { p = b + p.dropFirst(a.count) }
                        }
                        if p.hasPrefix("~/") { p = home + p.dropFirst(1) }
                        guard p.hasPrefix("/"), !p.contains("$"), !p.contains("*"),
                              ["sh", "py", "js", "mjs", "cjs", "ts", "rb", "pl"].contains((p as NSString).pathExtension),
                              !exists(p), !out.contains(where: { $0.0 == event && $0.1 == p }) else { continue }
                        out.append((event, p))
                    }
                }
            }
        }
        return out
    }

    // MARK: - memory

    /// Claude Code loads this much of MEMORY.md and leaves the rest.
    static let memoryLines = 200, memoryBytes = 25 * 1024

    public static func memory(_ text: String, path: String) -> Finding? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count - (text.hasSuffix("\n") ? 1 : 0)
        let kb = text.utf8.count / 1024
        guard lines > memoryLines || text.utf8.count > memoryBytes else { return nil }
        return Finding(id: "memory:\(path)", title: "Part of a memory index isn't being read",
                       why: "It is \(lines) lines and \(kb) KB. Claude loads the first 200 lines or 25 KB, whichever comes first, so what's below that is forgotten.",
                       fix: "Shorten \(path) to one line per note, and move the detail into the notes it points to.",
                       source: "https://code.claude.com/docs/en/memory")
    }

    // MARK: - summaries

    public struct Summaries: Equatable {
        public var all = 0
        /// Made because nobody had typed for about an hour, not because it was full.
        public var idle = 0
        public init(all: Int = 0, idle: Int = 0) { self.all = all; self.idle = idle }
    }

    /// This many in a week, and at least a third of them all, is worth saying.
    static let idleEnough = 5

    public static func idling(_ s: Summaries, settings: [[String: Any]]) -> Finding? {
        guard s.idle >= idleEnough, s.idle * 3 >= s.all,
              !settings.contains(where: { $0["idleCompaction"] as? Bool == false }) else { return nil }
        return Finding(id: "idle", title: "Desks are losing details while you're away",
                       why: "\(s.idle) of this week's \(s.all) conversation summaries happened because a desk sat for about an hour, not because it was full. Each one drops details.",
                       fix: "Set \"idleCompaction\": false in ~/.claude/settings.json. Coming back to a big conversation after an hour then uses more of your plan.",
                       source: reference + "#idlecompaction")
    }

    /// This week's summaries in one conversation. A single pass over the
    /// week's part of the file, a block at a time: these run to a gigabyte.
    public static func summaries(_ path: String, now: Double, block: Int = 8 << 20) -> Summaries {
        var out = Summaries()
        guard let fh = FileHandle(forReadingAtPath: path) else { return out }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: WrapNote.start(fh, size: size, before: now - WrapNote.window, block: block))
        var carry = Data(), spoke: Double?, more = true
        while more {
            more = autoreleasepool {
                guard let got = try? fh.read(upToCount: block), !got.isEmpty else { return false }
                carry.append(got)
                guard let end = carry.lastIndex(of: 0x0A) else { return true }
                let whole = carry[carry.startIndex...end]
                var from = whole.startIndex
                while let r = whole.range(of: WrapNote.mark, in: from..<whole.endIndex) {
                    let a = whole[whole.startIndex..<r.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? whole.startIndex
                    let b = whole[r.upperBound...].firstIndex(of: 0x0A) ?? whole.endIndex
                    from = b
                    guard let o = try? JSONSerialization.jsonObject(with: whole[a..<b]) as? [String: Any],
                          o["subtype"] as? String == "compact_boundary",
                          let t = (o["timestamp"] as? String).flatMap(Usage.iso)?.timeIntervalSince1970,
                          t >= now - WrapNote.window, t <= now + 60 else { continue }
                    out.all += 1
                    let meta = o["compactMetadata"] as? [String: Any]
                    // Recorded when it finished; writing it takes a minute or so.
                    let began = t - ((meta?["durationMs"] as? Double) ?? 0) / 1000
                    guard meta?["trigger"] as? String != "manual",
                          let last = lastSpoke(whole, before: a, earlierThan: began - 2) ?? spoke else { continue }
                    if (50 * 60...60 * 60).contains(began - last) { out.idle += 1 }
                }
                spoke = lastSpoke(whole, before: whole.endIndex, earlierThan: .infinity) ?? spoke
                carry = Data(carry[(end + 1)...])
                return true
            }
        }
        return out
    }

    /// When you or the agent last said something before a place in the file.
    private static func lastSpoke(_ d: Data, before: Data.Index, earlierThan limit: Double) -> Double? {
        var end = before
        while end > d.startIndex {
            let line = d[d.startIndex..<(end - 1)].lastIndex(of: 0x0A).map { $0 + 1 } ?? d.startIndex
            let one = d[line..<end]
            end = line
            guard one.range(of: Data(#""type":"assistant""#.utf8)) != nil || one.range(of: Data(#""type":"user""#.utf8)) != nil,
                  let o = try? JSONSerialization.jsonObject(with: one) as? [String: Any],
                  ["user", "assistant"].contains(o["type"] as? String),
                  let t = (o["timestamp"] as? String).flatMap(Usage.iso)?.timeIntervalSince1970, t < limit else { continue }
            return t
        }
        return nil
    }

    /// The model a conversation last answered on, from its last few megabytes.
    public static func lastModel(_ path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 4 << 20 ? size - (4 << 20) : 0)
        guard let d = try? fh.readToEnd(), let r = d.range(of: Data(#""model":"claude-"#.utf8), options: .backwards),
              let q = d[r.upperBound...].firstIndex(of: 0x22), q - r.upperBound < 60 else { return nil }
        return "claude-" + String(decoding: d[r.upperBound..<q], as: UTF8.self)
    }

    // MARK: - release notes

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        return y.lexicographicallyPrecedes(x)
    }

    /// The names in a setup that a release note could be about: settings,
    /// environment variables, hook events. One plain word ("model", "env")
    /// is in half the notes, so those are left out.
    public static func names(_ settings: [[String: Any]]) -> Set<String> {
        var out: Set<String> = []
        for s in settings {
            out.formUnion(s.keys)
            out.formUnion((s["env"] as? [String: Any] ?? [:]).keys)
            out.formUnion((s["hooks"] as? [String: Any] ?? [:]).keys)
        }
        return out.filter { $0.contains(where: { $0.isUppercase || $0 == "_" }) }
    }

    /// Notes about other people's setups.
    private static let elsewhere = ["Bedrock", "Vertex", "Foundry", "Google Cloud", "Enterprise", "gateway", "Self-hosted",
                                    "Windows", "Linux", "VSCode", "VS Code", "JetBrains", "Agent SDK", "managed"]

    /// What changed, after one version, in things this setup uses. New
    /// features and fixes are left out: they ask nothing of you.
    public static func notes(_ log: String, after: String, uses: Set<String>) -> [(version: String, text: String)] {
        var out: [(String, String)] = [], v = ""
        for line in log.split(separator: "\n") {
            if line.hasPrefix("## ") {
                v = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                if !newer(v, than: after) { break }
                continue
            }
            guard line.hasPrefix("- ") || line.hasPrefix("* ") else { continue }
            let text = String(line.dropFirst(2))
            guard ["Changed", "Removed", "Reverted", "Deprecated"].contains(where: text.hasPrefix),
                  !elsewhere.contains(where: text.contains) else { continue }
            // Only what is in backticks is a name; the odd pieces are.
            let code = text.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
            let words = Set(code.flatMap { $0.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }).map(String.init) })
            if !words.isDisjoint(with: uses) { out.append((v, text)) }
        }
        return out
    }

    public static func newest(_ log: String) -> String? {
        log.split(separator: "\n").first { $0.hasPrefix("## ") }.map { $0.dropFirst(3).trimmingCharacters(in: .whitespaces) }
    }

    static func notesFinding(_ n: [(version: String, text: String)], through: String) -> Finding? {
        guard !n.isEmpty else { return nil }
        let some = n.prefix(3).map { "\($0.version): \(clip($0.text, 220))" }
        let rest = n.count > 3 ? "\nAnd \(n.count - 3) more." : ""
        return Finding(id: "notes:\(through)",
                       title: n.count == 1 ? "A Claude Code change touches something you use" : "\(n.count) Claude Code changes touch things you use",
                       why: some.joined(separator: "\n") + rest,
                       fix: "Read these against the setup and say whether anything should change: "
                           + n.map { "[\($0.version)] \($0.text)" }.joined(separator: " "),
                       source: AgentVersions.changelogs["claude"] ?? "")
    }

    static func clip(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }

    // MARK: - the pass

    /// One look. `folders` are the Claude desks' folders, `conversations` the
    /// running ones' files, `claude` the folder Claude Code keeps things in.
    public static func run(claude: String, folders: [String], conversations: [String], notesFrom: String?,
                           now: Double = Date().timeIntervalSince1970) -> Result {
        let fm = FileManager.default, home = (claude as NSString).deletingLastPathComponent
        func json(_ p: String) -> [String: Any] {
            fm.contents(atPath: p).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        let user = json(claude + "/settings.json")
        var projects: [(folder: String, settings: [String: Any])] = []
        for f in Set(folders).sorted() where f != home {
            for n in ["settings.json", "settings.local.json"] {
                let s = json("\(f)/.claude/\(n)")
                if !s.isEmpty { projects.append((f, s)) }
            }
        }
        let others = projects.map(\.settings), all = [user] + others
        var r = Result()
        r.noDesks = conversations.isEmpty

        r.findings += carried(inUse: Set(conversations.compactMap(lastModel)), user: user, others: others)

        let week = conversations.reduce(into: Summaries()) { t, p in
            let s = summaries(p, now: now); t.all += s.all; t.idle += s.idle
        }
        if let f = idling(week, settings: all) { r.findings.append(f) }

        var gone: [(event: String, path: String)] = []
        for (folder, s) in [(nil as String?, user)] + projects.map({ ($0.folder as String?, $0.settings) }) {
            gone += missingScripts(s, project: folder, home: home, exists: fm.fileExists(atPath:))
        }
        for (path, e) in Dictionary(grouping: gone, by: \.path).sorted(by: { $0.key < $1.key }) {
            r.findings.append(Finding(id: "hook:\(path)", title: "A hook runs a script that isn't there",
                                      why: "\(Set(e.map(\.event)).sorted().joined(separator: " and ")) runs \(path), and there is no such file, so that hook does nothing.",
                                      fix: "Put the script back, correct its path, or remove the hook from the settings file that names it.",
                                      source: "https://code.claude.com/docs/en/hooks"))
        }

        let projectsRoot = claude + "/projects"
        for f in Set(folders.map { repo($0) }).sorted() {
            let p = Resume.claudeProjectDir(for: f, root: projectsRoot) + "/memory/MEMORY.md"
            if let d = fm.contents(atPath: p), let m = memory(String(decoding: d, as: UTF8.self), path: p) { r.findings.append(m) }
        }

        if let log = fm.contents(atPath: claude + "/cache/changelog.md").map({ String(decoding: $0, as: UTF8.self) }), let top = newest(log) {
            r.notesThrough = top
            if let from = notesFrom, let f = notesFinding(notes(log, after: from, uses: names(all)), through: top) { r.findings.append(f) }
        }

        if !user.isEmpty, !all.contains(where: { $0["cleanupPeriodDays"] != nil }) {
            r.findings.append(Finding(id: "cleanup", title: "Old conversations are deleted after 30 days",
                                      why: "Claude Code removes a conversation nobody has used for 30 days, without saying so. That is its default, and nothing in your settings changes it.",
                                      fix: "To keep them, set \"cleanupPeriodDays\" in ~/.claude/settings.json to a large number, such as 3650. They take up disk space.",
                                      source: reference + "#cleanupperioddays"))
        }
        return r
    }

    /// The folder Claude Code files a project's memory under: its repository.
    static func repo(_ folder: String) -> String {
        var p = folder
        while p.count > 1 {
            if FileManager.default.fileExists(atPath: p + "/.git") { return p }
            p = (p as NSString).deletingLastPathComponent
        }
        return folder
    }

    // MARK: - words

    /// Made up, for a snapshot.
    public static var demo: [Finding] {
        carried(inUse: ["claude-opus-9-1"], user: ["modelSettings": ["claude-opus-9": ["autoCompactWindow": 1_000_000]]], others: [])
            + [idling(Summaries(all: 14, idle: 11), settings: [])].compactMap { $0 }
            + [notesFinding([("9.9.9", "Changed `PostToolUse` hooks to run once for each file in an edit, not once for the whole edit")], through: "9.9.9")].compactMap { $0 }
    }

    public static func cardText(_ f: [Finding]) -> String {
        f.map { "\($0.title)\n\($0.why)" }.joined(separator: "\n\n")
    }

    /// To paste into a desk: the findings, and to ask before touching anything.
    public static func forDesk(_ f: [Finding]) -> String {
        "Coldfall checked this Mac's Claude Code setup and found the following. Check each one against the files, "
            + "tell me what you would change and why, and change nothing until I say so.\n\n"
            + f.enumerated().map { "\($0.offset + 1). \($0.element.title). \($0.element.why)\n   Suggested: \($0.element.fix)\n   Source: \($0.element.source)" }
            .joined(separator: "\n\n")
    }
}
