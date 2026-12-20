import Foundation

/// Which model a Claude desk runs on, and what the big-model desks would cost on Sonnet.
///
/// Token counts can't tell routine work from hard work, so nothing here guesses which
/// desks are routine: it lists the desks on Opus or Fable with what the same work would
/// have cost on Sonnet, and the person picks. A desk's `model` reaches Claude as
/// `--model`, the one setting that beats an agent file's `model:` line (ANTHROPIC_MODEL
/// does not: tried on Claude Code 2.1, 2026-12-20). A desk with its own command gets it
/// as `COLDFALL_CLAUDE_MODEL`, for the command to pass on, as with McpTrim.
public enum DeskModel {
    public static let envKey = "COLDFALL_CLAUDE_MODEL"
    /// What Use Sonnet writes.
    public static let smaller = "sonnet"

    /// A model name goes into a shell command: letters, digits and - . _ [ ] only.
    public static func valid(_ m: String) -> Bool {
        !m.isEmpty && m.count <= 64 && m.allSatisfy { $0.isLetter || $0.isNumber || "-._[]".contains($0) }
    }

    /// The variable for a Claude desk's own command, or nil.
    public static func env(_ d: Desk) -> String? {
        guard d.runtime == "claude", d.command != nil, let m = d.model, valid(m) else { return nil }
        return "\(envKey)=\(m)"
    }

    /// Whether a desk's own command passes the model on (its script names the variable).
    public static func commandHonors(_ command: String) -> Bool {
        guard let first = command.split(separator: " ").first else { return false }
        let path = NSString(string: String(first)).expandingTildeInPath
        guard let d = FileManager.default.contents(atPath: path), d.count < 1_000_000 else { return false }
        return String(decoding: d, as: UTF8.self).contains(envKey)
    }

    /// One desk on a big model.
    public struct Row: Equatable {
        public let desk: String
        /// "opus" or "fable": most of its tokens ran there.
        public let family: String
        public let usd: Double
        public let onSonnet: Double
        /// The desk's `model`, when it has one (then it starts on that already).
        public let pinned: String?
        /// False when its own command doesn't pass the model on, so Use Sonnet would change nothing.
        public let canSwitch: Bool
        public var saving: Double { usd - onSonnet }
    }

    /// Claude desks that ran mostly on Opus or Fable and would have cost at least `least`
    /// dollars less on Sonnet, plus desks already switched (so they can be switched back),
    /// most to save first.
    public static func rows(_ t: Tokenomics, desks: [Desk], least: Double = 5,
                            honors: (String) -> Bool = commandHonors) -> [Row] {
        var out: [Row] = []
        for d in desks where d.runtime == "claude" && d.host == nil {
            let title = Reopen.title(of: d)
            guard let s = t.byDesk[title] else { continue }
            let total = s.byModel.values.reduce(0, +)
            guard total > 0 else { continue }
            let big = ["opus", "fable"].max { s.byModel[$0, default: 0] < s.byModel[$1, default: 0] } ?? "opus"
            let share = Double(s.byModel["opus", default: 0] + s.byModel["fable", default: 0]) / Double(total)
            let sonnet = Pricing.cost(model: "claude-sonnet-5-5", fresh: s.fresh, read: s.cacheRead,
                                      write: s.cacheWrite, output: s.output)
            let pinned = d.model.flatMap { $0.isEmpty ? nil : $0 }
            if pinned == nil, share <= 0.5 || s.usd - sonnet < least { continue }
            if pinned != nil, s.usd <= 0 { continue }
            let can = d.command.map(honors) ?? true
            out.append(Row(desk: d.name, family: big, usd: s.usd, onSonnet: sonnet, pinned: pinned, canSwitch: can))
        }
        return out.sorted { ($0.pinned == nil ? 0 : 1, -$0.saving) < ($1.pinned == nil ? 0 : 1, -$1.saving) }
    }

    /// The desks with `name` set to `model`, or back to the default with nil.
    public static func set(_ desks: [Desk], _ name: String, to model: String?) -> [Desk] {
        desks.map { d in
            guard d.name == name else { return d }
            var n = d; n.model = model.flatMap { valid($0) ? $0 : nil }; return n
        }
    }
}
