import Foundation

/// Messages one desk sends another, held until the person approves them.
///
/// Desks hand each other work with `coldfall-cli send`, `ask` and `wake`, and
/// the message is typed straight in. For a desk where that's too much trust
/// (one that spends money, writes to the outside world, or just matters),
/// the person can turn on review: a message from another desk then waits in
/// Needs You, where it can be approved as it is, edited first, or dropped.
/// The idea is Agent Hub's "review before relay"
/// (github.com/ichikuruma22-star/agent-hub).
///
/// Only messages from a desk are held: one typed by the person, from the
/// phone or a terminal outside any desk, goes straight in.
public enum RelayReview {
    public struct Held: Codable, Equatable {
        public let id: String
        public let from: String
        public let to: String
        public var text: String
        public let at: Double
        public init(id: String = UUID().uuidString, from: String, to: String, text: String,
                    at: Double = Date().timeIntervalSince1970) {
            self.id = id; self.from = from; self.to = to; self.text = text; self.at = at
        }
    }

    /// The most kept waiting; past that the oldest goes, so a desk sending in
    /// a loop can't pile up without end.
    public static let maxHeld = 20

    /// Whether a message to `to` from `from` waits for review.
    public static func holds(to: String, from: String?, reviewed: [String]) -> Bool {
        guard let from, !from.isEmpty, from != to else { return false }
        return reviewed.contains(to)
    }

    /// `list` with `h` added, at most `maxHeld` kept.
    public static func adding(_ h: Held, to list: [Held]) -> [Held] {
        Array((list + [h]).suffix(maxHeld))
    }

    /// What the sending desk is told.
    public static func heldMessage(to: String) -> String {
        "Held for review: messages to \(to) wait in Coldfall until the person at the Mac approves them. "
            + "Nothing was typed yet, and it goes in once approved, so don't send it again."
    }

    /// The exit code `send`, `ask` and `wake` use for a held message.
    public static let exitCode: Int32 = 5
}
