import Foundation

/// Corrections worth keeping: `coldfall-cli keep --from <desk> "the rule" --said "your words"`.
///
/// You correct an agent ("don't set deadlines in holiday weeks"), it does
/// better for the rest of that conversation, and the next one makes the same
/// mistake. So the desk may ask to keep it: a card in Needs You (a Decision
/// with a rule in it) with your words, the rule as it would be kept, and three
/// answers: for this desk, for every desk, or just this time.
///
/// Coldfall keeps them, not the agent, since an agent asked to remember is
/// what went wrong in the first place. They are lines in one file anyone can
/// read and edit (`rules.md` beside desks.toml), and a hook hands a desk its
/// own when Claude Code starts, resumes, clears or summarises a conversation.
/// Nothing gets into the file without a press on its card, showing it whole.
///
/// Like the edit guard: a script that only reads a file on this Mac, only for
/// desks Coldfall started, and only once the person has turned it on.
public enum KeptRules {
    public struct Rule: Codable, Equatable {
        /// The rule as it would be kept.
        public var text: String
        /// What the desk says you said.
        public var said: String?
        public init(text: String, said: String? = nil) { self.text = text; self.said = said }
    }

    /// Shown whole or refused, never cut. The hook's output has a limit
    /// (10,000 characters), so a list does too.
    public static let maxRule = 230, maxSaid = 200, maxEach = 20
    public static let everyDesk = "Every desk"
    public static var path: String { (Limits.configDir as NSString).appendingPathComponent("rules.md") }
    public static let usage = """
        usage: coldfall-cli keep --from <your desk> "the rule, in one line" [--said "what the person said"]
               coldfall-cli rules [<desk>|on|off]
        """

    // MARK: asking

    public enum Parsed: Equatable { case ask(desk: String, Rule), wrong(String) }

    public static func parse(_ args: [String]) -> Parsed {
        var from: String?, said: String?, words: [String] = [], i = 0
        while i < args.count {
            let a = args[i]
            if a == "--from" || a == "--said" {
                guard i + 1 < args.count else { return .wrong("\(a) needs something after it.") }
                i += 1
                if a == "--from" { from = args[i] } else { said = args[i] }
            } else if a.hasPrefix("--") { return .wrong("There's no \(a).") } else { words.append(a) }
            i += 1
        }
        guard let desk = from, !desk.isEmpty else { return .wrong("Say which desk is asking, with --from.") }
        let r = clean(Rule(text: words.joined(separator: " "), said: said))
        return problem(r).map(Parsed.wrong) ?? .ask(desk: desk, r)
    }

    static func clean(_ r: Rule) -> Rule {
        let said = r.said.map { Notice.clean($0, max: .max) }
        return Rule(text: Notice.clean(r.text, max: .max), said: said?.isEmpty == false ? said : nil)
    }

    static func problem(_ r: Rule) -> String? {
        if r.text.isEmpty { return "There's no rule to keep." }
        if r.text.count > maxRule { return "Keep the rule to \(maxRule) characters: it's shown whole, and read at every start." }
        if (r.said?.count ?? 0) > maxSaid { return "Keep --said to \(maxSaid) characters." }
        return nil
    }

    /// Why this desk can't ask to keep it, or nil.
    public static func refusal(_ r: Rule, desk: Desk, on: Bool, text: String = read(), declined: [String] = declined()) -> String? {
        if let p = problem(r) { return p }
        guard desk.runtime == "claude", desk.host == nil else { return "Kept rules reach Claude desks on this Mac only, so \(desk.name) can't use them. Save it in your own notes." }
        guard on else { return "Kept rules are off. The person can turn them on in Coldfall's Settings, Agents. Until then, save it in your own notes." }
        let mine = rules(for: desk, in: text)
        if (mine.every + mine.own).contains(where: { same($0, r.text) }) { return "That's already a kept rule." }
        if declined.contains(where: { same($0, r.text) }) { return "The person was asked about that one and chose not to keep it. Don't ask again." }
        return nil
    }

    static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }
    static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Its card: a decision whose answers are always these three.
    public static func card(_ r: Rule, desk: String, id: String? = nil, time: Double = Date().timeIntervalSince1970) -> Decision.Item {
        var d = Decision.Item(desk: desk, question: "Keep this for later work?",
                              facts: r.said.map { ["You said: \u{201C}\($0)\u{201D}"] } ?? [],
                              options: [.init(label: desk.count <= 30 ? "Keep it for \(desk)" : "Keep it for this desk", why: "It follows this from now on"),
                                        .init(label: "Keep it for every desk", why: "Every Claude desk, from its next start"),
                                        .init(label: "Just this time")], best: 0, time: time)
        if let id { d.id = id }
        d.keep = clean(r)
        return d
    }

    /// An answer to its card: kept, or remembered as turned down. Nil when
    /// it's done, or why it couldn't be.
    public static func settle(_ d: Decision.Item, _ option: Int, desks: [Desk], path: String = path) -> String? {
        guard let r = d.keep else { return nil }
        guard option < 2 else { decline(r.text); return nil }
        let desk = desks.first { $0.name == d.desk } ?? Desk(name: d.desk)
        guard let next = adding(r.text, to: read(path), heading: option == 1 ? everyDesk : heading(desk), desk: option == 1 ? nil : desk.name) else {
            return "There are \(maxEach) rules there already. Take one out of rules.md first."
        }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard (try? next.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return "rules.md couldn't be written." }
        return nil
    }

    /// What the desk is told.
    public static func message(_ d: Decision.Item, _ option: Int) -> String? {
        guard let r = d.keep else { return nil }
        switch option {
        case 0: return "Keep this as a rule for this desk: \"\(r.text)\" Coldfall has saved it and gives it to you at every start, so there's no need to save it yourself."
        case 1: return "Keep this as a rule for every desk: \"\(r.text)\" Coldfall has saved it and gives it to each one at every start, so there's no need to save it yourself."
        case 2: return "Just this time, don't keep it as a rule: \"\(r.text)\""
        default: return nil
        }
    }

    /// What the person sees once it's answered.
    static func done(_ d: Decision.Item, _ option: Int, told: Bool) -> String {
        if option == 2 { return "Not kept as a rule." }
        return "Kept for \(option == 1 ? "every desk" : d.desk)." + (told ? "" : " \(d.desk) couldn't be told now; it gets it when it next starts.")
    }

    // MARK: turned down

    static var declinedPath: String { (RemoteOpen.root as NSString).appendingPathComponent("rules-declined.json") }
    public static func declined() -> [String] {
        FileManager.default.contents(atPath: declinedPath).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }
    static func decline(_ text: String) {
        Secret.folder(RemoteOpen.root)
        let all = (declined().filter { !same($0, text) } + [text]).suffix(200)
        if let d = try? JSONEncoder().encode(Array(all)) { _ = Secret.write(d, to: declinedPath) }
    }

    // MARK: the file

    /// `## work`, or `## cpa (money)` for a desk whose script calls it
    /// something else: the hook only knows the name the script exports.
    static func heading(_ d: Desk) -> String {
        let t = Reopen.title(of: d)
        return t == d.name ? d.name : "\(d.name) (\(t))"
    }
    static let intro = """
        # Rules you kept

        Coldfall gives these to a Claude desk each time it starts. Add, change or delete a line
        starting with "- " and it counts from the desk's next start.

        """

    /// An empty file, saying what goes in it.
    public static func start(_ path: String = path) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? (intro + "\n## " + everyDesk + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    public static func read(_ path: String = path) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    static func title(_ line: String) -> String? {
        line.hasPrefix("## ") ? line.dropFirst(3).trimmingCharacters(in: .whitespaces) : nil
    }
    static func items(under heading: (String) -> Bool, in text: String) -> [String] {
        var on = false, out: [String] = []
        for l in text.components(separatedBy: "\n") {
            if let t = title(l) { on = heading(t) } else if on, l.hasPrefix("- ") { out.append(l.dropFirst(2).trimmingCharacters(in: .whitespaces)) }
        }
        return out.filter { !$0.isEmpty }
    }

    static func isHeading(_ t: String, of desk: String) -> Bool { t == desk || t.hasPrefix(desk + " (") }

    public static func rules(for d: Desk, in text: String = read()) -> (every: [String], own: [String]) {
        (items(under: { $0 == everyDesk }, in: text), items(under: { isHeading($0, of: d.name) }, in: text))
    }

    /// The file with this line under that heading, everything else in it as
    /// it was. Nil when that list is full.
    static func adding(_ rule: String, to text: String, heading h: String, desk: String? = nil) -> String? {
        func mine(_ t: String) -> Bool { desk.map { isHeading(t, of: $0) } ?? (t == h) }
        let there = items(under: mine, in: text)
        if there.contains(where: { same($0, rule) }) { return text }
        guard there.count < maxEach else { return nil }
        var lines = (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? intro : text).components(separatedBy: "\n")
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        if let a = lines.firstIndex(where: { title($0).map(mine) == true }) {
            var b = lines[(a + 1)...].firstIndex { title($0) != nil } ?? lines.count
            while b > a + 1, lines[b - 1].trimmingCharacters(in: .whitespaces).isEmpty { b -= 1 }
            lines.insert("- " + rule, at: b)
        } else { lines += ["", "## " + h, "- " + rule] }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A renamed desk keeps its rules.
    public static func rename(from old: String, to new: String, path: String = path) {
        let text = read(path)
        let next = text.components(separatedBy: "\n").map { l in
            title(l).map { isHeading($0, of: old) ? "## " + new + $0.dropFirst(old.count) : l } ?? l
        }.joined(separator: "\n")
        if next != text { try? next.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    // MARK: the hook

    public static let marker = "kept-rules.sh"
    static let event = "SessionStart"
    public static var scriptPath: String { (Limits.configDir as NSString).appendingPathComponent(marker) }

    /// What a session-start hook prints is added to the conversation.
    /// `COLDFALL_RULES` is for tests.
    public static let script = #"""
        #!/bin/sh
        # Installed by Project Coldfall. Gives a desk the rules you kept for it (rules.md
        # beside this script) when its conversation starts. Only reads that file; sends
        # nothing anywhere. Turn it off in Coldfall's Settings, Agents.
        cat >/dev/null
        [ -n "$CLAUDE_DESK" ] || exit 0
        rules="${COLDFALL_RULES:-$HOME/.config/coldfall/rules.md}"
        [ -f "$rules" ] || exit 0
        KEPT_DESK="$CLAUDE_DESK" awk '
          BEGIN { me = ENVIRON["KEPT_DESK"]; tail = " (" me ")" }
          /^## / {
            h = substr($0, 4); sub(/^[ \t]+/, "", h); sub(/[ \t\r]+$/, "", h)
            n = length(h) - length(tail)
            on = (h == "Every desk" || h == me || index(h, me " (") == 1 || (n > 0 && substr(h, n + 1) == tail))
            next
          }
          on && /^- / { if (!n0++) print "Rules the person kept for this desk in Coldfall. They approved each one, so follow them without being reminded. If what they say now is different, what they say now wins."; print }
        ' "$rules"
        exit 0
        """#

    @discardableResult
    public static func writeScript(to path: String = scriptPath) -> Bool {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard (try? script.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return true
    }
    @discardableResult
    public static func refreshScript(path: String = scriptPath) -> Bool {
        guard let old = try? String(contentsOfFile: path, encoding: .utf8), old != script else { return false }
        return writeScript(to: path)
    }

    static func ours(_ h: [String: Any]) -> Bool { (h["command"] as? String)?.contains(marker) == true }

    public static func installed(in json: [String: Any]) -> Bool {
        (((json["hooks"] as? [String: Any])?[event]) as? [[String: Any]] ?? []).contains { ($0["hooks"] as? [[String: Any]] ?? []).contains(where: ours) }
    }
    /// The settings with Coldfall's entry added, or nil when it's there.
    public static func adding(to json: [String: Any], script: String) -> [String: Any]? {
        guard !installed(in: json) else { return nil }
        var j = json, hooks = j["hooks"] as? [String: Any] ?? [:]
        hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + [["hooks": [["type": "command", "command": Shell.quote(script)]]]]
        j["hooks"] = hooks
        return j
    }
    /// Without it, every other hook left as it was; nil when it isn't there.
    public static func removing(from json: [String: Any]) -> [String: Any]? {
        guard installed(in: json), var hooks = json["hooks"] as? [String: Any] else { return nil }
        let left = (hooks[event] as? [[String: Any]] ?? []).compactMap { rule -> [String: Any]? in
            var r = rule
            let hs = rule["hooks"] as? [[String: Any]] ?? [], kept = hs.filter { !ours($0) }
            if kept.isEmpty, !hs.isEmpty { return nil }
            r["hooks"] = kept
            return r
        }
        hooks[event] = left.isEmpty ? nil : left
        var j = json
        j["hooks"] = hooks.isEmpty ? nil : hooks
        return j
    }

    /// On for the account this desk uses.
    public static func isOn(for d: Desk, home: String = NSHomeDirectory()) -> Bool {
        DoneSignal.claudeSettings(desks: [d], home: home).allSatisfy { DoneSignal.readJSON($0).map(installed(in:)) ?? false }
    }
    public static var isInstalled: Bool {
        DoneSignal.readJSON(NSString(string: "~/.claude/settings.json").expandingTildeInPath).map(installed(in:)) ?? false
    }
    public static func installedAnywhere(desks: [Desk], home: String = NSHomeDirectory()) -> Bool {
        DoneSignal.claudeSettings(desks: desks, home: home).contains { DoneSignal.readJSON($0).map(installed(in:)) ?? false }
    }

    @discardableResult
    public static func install(desks: [Desk], home: String = NSHomeDirectory(), script: String = scriptPath) -> [String] {
        guard writeScript(to: script) else { return ["Could not write \(script)"] }
        return DoneSignal.claudeSettings(desks: desks, home: home).compactMap { s in
            guard FileManager.default.fileExists(atPath: (s as NSString).deletingLastPathComponent) else { return nil }
            guard let j = DoneSignal.readJSON(s) else { return "Left \(s) alone: it isn't valid JSON." }
            guard let next = adding(to: j, script: script) else { return "Already on in \(s)" }
            return DoneSignal.writeJSON(next, to: s) ? "Turned on in \(s)" : "Could not write \(s)"
        }
    }
    /// The rules themselves stay.
    @discardableResult
    public static func uninstall(desks: [Desk], home: String = NSHomeDirectory(), script: String = scriptPath) -> [String] {
        let log = DoneSignal.claudeSettings(desks: desks, home: home).compactMap { s -> String? in
            guard FileManager.default.fileExists(atPath: s), let j = DoneSignal.readJSON(s), let next = removing(from: j) else { return nil }
            return DoneSignal.writeJSON(next, to: s) ? "Removed from \(s)" : "Could not write \(s)"
        }
        try? FileManager.default.removeItem(atPath: script)
        return log
    }
}
