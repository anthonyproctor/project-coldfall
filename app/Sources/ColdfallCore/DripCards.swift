import Foundation

/// The cards that drop from the notch when you point at Drip: what is waiting
/// on you first, then what just finished, reminders, and desks at work.
///
/// A question can be answered from its card, under the same rule as Needs You
/// and Activity (the desk must still show that question), and one more: only
/// when the whole question fits on the card. Nobody should press Yes on a
/// command they can see half of.
public enum DripCards {
    public enum State: Equatable { case needs, finished, reminder, working }

    public struct Card: Equatable {
        public let state: State
        public let title: String
        public let what: String
        /// The state in words, under it.
        public let label: String
        /// Answers to press. Empty: click the card to go there.
        public let options: [Prompt.Option]
        /// What it came from, for answering, opening and dismissing; nil for
        /// a desk that finished or is working.
        public let need: ActivityModel.Need?
        /// The desk a click opens, when it is about one.
        public let desk: String?
        public init(state: State, title: String, what: String, label: String, options: [Prompt.Option] = [], need: ActivityModel.Need? = nil, desk: String? = nil) {
            self.state = state; self.title = title; self.what = what; self.label = label
            self.options = options; self.need = need; self.desk = desk
        }
    }

    public struct Hand: Equatable {
        public let cards: [Card]
        /// How many didn't fit.
        public let more: Int
        public init(cards: [Card], more: Int) { self.cards = cards; self.more = more }
    }

    public static let most = 4
    static let maxWhat = 180, maxLines = 5, maxLabel = 80

    /// A question in full: what it asks, and all of what it is about.
    static func whole(_ p: Prompt) -> String {
        ([p.question] + p.context).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A question about changing a file: what changes is a diff further up
    /// the screen, which the card doesn't have and can't tell it is missing.
    static func isEdit(_ p: Prompt) -> Bool {
        let words = Set(p.question.lowercased().split { !$0.isLetter }.map(String.init))
        return !words.isDisjoint(with: ["edit", "edits", "create", "write", "overwrite", "change", "changes", "delete", "apply", "patch"])
    }

    /// Its answers, when all of it can be read on the card.
    static func answers(_ p: Prompt) -> [Prompt.Option] {
        let t = whole(p)
        guard !isEdit(p) else { return [] }
        guard !t.isEmpty, t.count <= maxWhat, t.split(separator: "\n").count <= maxLines,
              // The reader keeps so many lines of context; at that many there may be more.
              p.context.count < Prompt.maxContext,
              p.options.allSatisfy({ $0.label.count <= maxLabel }) else { return [] }
        return ActivityModel.options(p)
    }

    /// `finished`: desks with an answer you haven't looked at, and what they were on.
    public static func deal(needs: [ActivityModel.Need], finished: [(desk: String, what: String)], busy: [ActivityModel.Busy]) -> Hand {
        var out: [Card] = []
        for n in needs where n.waits {
            if let p = n.prompt {
                let a = answers(p)
                out.append(Card(state: .needs, title: n.desk, what: clip(whole(p)), label: a.isEmpty ? "Needs you. Click to read it all" : "Needs you",
                                options: a, need: n, desk: n.desk))
            } else {
                out.append(Card(state: .needs, title: n.title, what: clip(n.what), label: n.main ?? "Needs you", need: n, desk: n.isDesk ? n.desk : nil))
            }
        }
        let asking = Set(needs.filter(\.waits).map(\.desk))
        for f in finished where !asking.contains(f.desk) {
            out.append(Card(state: .finished, title: f.desk, what: clip(f.what), label: "Just finished", desk: f.desk))
        }
        for n in needs where !n.waits {
            out.append(Card(state: .reminder, title: n.desk, what: clip(n.what), label: n.kind == .stayedOpen ? "Stayed open" : "Reminder", need: n, desk: n.isDesk ? n.desk : nil))
        }
        for b in busy { out.append(Card(state: .working, title: b.desk, what: clip(b.doing), label: "Working", desk: b.desk)) }
        guard out.count > most else { return Hand(cards: out, more: 0) }
        return Hand(cards: Array(out.prefix(most)), more: out.count - most)
    }

    /// Whether a button that has been up this long takes a press.
    public static func canPress(drawnFor t: TimeInterval) -> Bool { t >= 0.7 }

    static func clip(_ s: String) -> String { s.count <= maxWhat ? s : String(s.prefix(maxWhat - 1)) + "…" }

    /// When the pointer opens and closes them. Going past on the way to a
    /// menu doesn't open them, and a slip off the edge doesn't close them.
    public struct Hover {
        public static let opens: TimeInterval = 0.18, closes: TimeInterval = 0.45
        public private(set) var isOpen = false
        private var since: Double?
        public init() {}
        /// `near`: over Drip while shut, over Drip or the cards while open.
        /// `pressed`: a button is down, so something is being dragged past.
        public mutating func update(near: Bool, pressed: Bool, at now: Double) {
            guard near != isOpen, !(pressed && !isOpen) else { since = nil; return }
            guard let s = since else { since = now; return }
            if now - s >= (isOpen ? Self.closes : Self.opens) { isOpen.toggle(); since = nil }
        }
        /// Shut at once: a card was clicked.
        public mutating func shut() { isOpen = false; since = nil }
    }
}
