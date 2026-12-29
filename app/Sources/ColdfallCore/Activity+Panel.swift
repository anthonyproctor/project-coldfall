import Foundation

/// What the Activity panel shows, worked out from what Coldfall already
/// knows: desks waiting on you, desks at work, helpers working across desks,
/// and each vendor's quota. A value, so the panel redraws only when it changes.
public enum ActivityModel {

    public struct Need: Equatable {
        public let desk: String
        /// The question, or what the card is about.
        public let what: String
        /// Answers that can be pressed from here: a prompt's options. Empty
        /// for anything else (a notice, a pull request): Needs You has those.
        public let options: [Prompt.Option]
        public let since: Double?
        /// The question the options were read from: an answer is pressed
        /// only while the desk still shows it.
        public let prompt: Prompt?
        /// False for a card about the Mac, the setup or a repository: there is no desk to open.
        public let isDesk: Bool
        public let kind: Kind
        public init(desk: String, what: String, options: [Prompt.Option], since: Double?, prompt: Prompt? = nil, isDesk: Bool = true,
                    kind: Kind = .question) {
            self.desk = desk; self.what = what; self.options = options; self.since = since; self.prompt = prompt; self.isDesk = isDesk
            self.kind = kind
        }

        /// What the card is headed with.
        public var title: String { kind == .reminder ? "Reminder from \(desk)" : desk }
        /// The small tag beside it. A desk that left a note isn't waiting on you.
        public var tag: String {
            switch kind {
            case .reminder: return "REMINDER"
            case .decision: return "DECISION"
            case .rule: return "KEEP A RULE?"
            case .stayedOpen: return "STAYED OPEN"
            case .newAgent: return "NEW AGENT"
            default: return "NEEDS YOU"
            }
        }
        /// The main button, which goes straight to what the card is about.
        /// Nil when its own answers are the buttons, or Open Desk is.
        public var main: String? {
            switch kind {
            case .question: return options.isEmpty ? "Open Needs You" : nil
            case .decision, .rule: return "Open Needs You"
            case .reminder, .stayedOpen: return isDesk ? nil : "Open Needs You"
            case .memory: return "Open Memory"
            case .pullRequest: return "Open Pull Request"
            case .message: return "Review Message"
            case .setup: return "See What It Found"
            case .sourcing: return "See Task"
            case .newAgent: return "Add Desk"
            }
        }
        /// Whether it can be put away from here. A question can only be answered.
        public var dismisses: Bool {
            switch kind {
            case .reminder, .stayedOpen, .memory, .pullRequest, .setup, .newAgent: return true
            case .question, .message, .sourcing, .decision, .rule: return false
            }
        }
        /// Whether something is held up until you act.
        public var waits: Bool { kind != .reminder && kind != .stayedOpen && kind != .newAgent }
    }

    /// What put a card up.
    public enum Kind: Equatable {
        /// A question on the desk's own screen.
        case question
        /// A note a desk left (`coldfall-cli notify`). It outlives the desk being stopped.
        case reminder
        /// Why a desk didn't stop when it was wrapped up (WrapUp).
        case stayedOpen
        /// A question it put up with answers to pick (Decision). The desk may be working.
        case decision
        /// A correction to keep (KeptRules).
        case rule
        case memory, pullRequest, message, setup, sourcing
        /// An agent file with no desk yet (NewAgents).
        case newAgent
    }

    public struct Busy: Equatable {
        public let desk: String
        public let doing: String
        public let model: String?
        public let helpers: Int
        public let since: Double?
        public init(desk: String, doing: String, model: String?, helpers: Int, since: Double?) {
            self.desk = desk; self.doing = doing; self.model = model; self.helpers = helpers; self.since = since
        }
    }

    /// The most option buttons a card has room for; past that, Open Desk.
    public static let maxOptions = 3

    /// A prompt's options as buttons: kept only when they fit.
    public static func options(_ p: Prompt?) -> [Prompt.Option] {
        guard let p, p.options.count <= maxOptions else { return [] }
        return p.options
    }

    /// Helpers working on any desk, newest first, named with their desk.
    public static func helpers(_ byDesk: [String: [Helpers.Helper]], now: Double, limit: Int = 6) -> [Helpers.Helper] {
        var out: [Helpers.Helper] = []
        for (desk, hs) in byDesk {
            for h in hs where h.working(now: now) {
                var c = h; c.kind = "\(desk) · \(h.kind)"
                out.append(c)
            }
        }
        return Array(out.sorted { $0.lastAt > $1.lastAt }.prefix(limit))
    }

    /// The line under "Activity": "1 needs you · 2 working", or that all is quiet.
    public static func summary(needs: Int, busy: Int, reminders: Int = 0) -> String {
        if needs == 0 && busy == 0 && reminders == 0 { return "Nothing waiting, nothing working" }
        var parts: [String] = []
        if needs > 0 { parts.append(needs == 1 ? "1 needs you" : "\(needs) need you") }
        if reminders > 0 { parts.append(reminders == 1 ? "1 reminder" : "\(reminders) reminders") }
        if busy > 0 { parts.append("\(busy) working") }
        return parts.joined(separator: " · ")
    }

    /// Everything the panel draws except how long ago each thing was. While
    /// this stays the same only the times are rewritten, so a button isn't
    /// replaced under the pointer every second.
    public struct Drawn: Equatable {
        let needs: [Need], busy: [Busy], helpers: [Helpers.Helper], quota: [String]
        public init(needs: [Need], busy: [Busy], helpers: [Helpers.Helper], limits: [VendorLimits], now: Double) {
            self.needs = needs.map { Need(desk: $0.desk, what: $0.what, options: $0.options, since: nil, prompt: $0.prompt, isDesk: $0.isDesk, kind: $0.kind) }
            self.busy = busy.map { Busy(desk: $0.desk, doing: $0.doing, model: $0.model, helpers: $0.helpers, since: nil) }
            self.helpers = helpers.map {
                Helpers.Helper(id: $0.id, kind: $0.kind, task: $0.task, steps: Array($0.steps.suffix(1)),
                               lastAt: 0, finished: $0.finished, total: 0)
            }
            quota = limits.map { l in
                l.title + l.byline + l.rows(now: Date(timeIntervalSince1970: now)).map { "\($0.label)\($0.resets ?? "")\($0.used)" }.joined()
            }
        }
    }

    /// "20s", "4m", "2h" since a moment.
    public static func ago(_ t: Double?, now: Double) -> String {
        guard let t else { return "" }
        let s = Int(max(0, now - t))
        return s < 60 ? "\(s)s" : (s < 3600 ? "\(s / 60)m" : "\(s / 3600)h")
    }
}
