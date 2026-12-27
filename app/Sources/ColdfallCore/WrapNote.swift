import Foundation

/// "wrap up?" beside a desk whose conversation keeps being summarised.
///
/// Claude can hold only so much of a conversation; when it is full, the
/// older part becomes a summary and details go. A desk that this happens to
/// day after day is one to wrap up and start clean, and Coldfall asks about
/// that when a big conversation is reopened (Reopen). But a desk that keeps
/// running through quits and updates is never reopened: on 2026-12-24 one
/// had been in a single conversation since September, summarised 78 times,
/// and nothing on screen had said so.
///
/// So: five summaries in a week, in the conversation it is in now, puts a
/// quiet note on the desk's row while it rests. It stays two days, then
/// keeps away for the rest of the week. Nothing is stopped or restarted.
public enum WrapNote {
    /// This many summaries in `window` is a conversation to wrap up.
    public static let enough = 5
    public static let window: TimeInterval = 7 * 86_400
    /// How long the note stays once shown, before it keeps quiet until a
    /// week after it first appeared.
    public static let stays: TimeInterval = 2 * 86_400

    /// Whether to show the note, given when it was last put up (nil: never).
    /// `starts` is true when this is a new showing, to be remembered.
    public static func decide(count: Int, notedAt: Double?, now: Double) -> (show: Bool, starts: Bool) {
        guard count >= enough else { return (false, false) }
        guard let at = notedAt, now - at < window, at <= now else { return (true, true) }
        return (now - at < stays, false)
    }

    public static let note = "wrap up?"

    public static func tip(desk: String, count: Int) -> String {
        "\(desk)'s conversation has filled up and been summarised \(count) times this week, and details get lost each time. "
            + "When you're between topics, right-click it and choose Wrap Up for a Fresh Start: it saves its notes, "
            + "and you begin a clean conversation. This one stays in Conversations."
    }

    public static let menuTitle = "Wrap Up for a Fresh Start…"
    public static let menuSubtitle = "It saves what matters to its notes and stops. Opening it again starts clean; the old conversation is kept."

    /// Before asking the desk to save its notes: this types into it.
    public static func question(desk: String, count: Int) -> (title: String, body: String) {
        ("Wrap up \(desk)?",
         (count > 0 ? "Its conversation has been summarised \(count) times this week. " : "")
            + "\(desk) is asked to save what matters to its notes, and it stops once it confirms they're saved. "
            + "Opening it again offers a clean conversation. Nothing is deleted.")
    }

    /// A desk's count as last read in the background, kept so that opening
    /// the desk reads nothing. It is about one conversation: after a fresh
    /// start it no longer applies.
    public struct Remembered: Codable, Equatable {
        public let path: String, count: Int
        /// When the conversation had last been used.
        public let used: Double
        public init(path: String, count: Int, used: Double) { self.path = path; self.count = count; self.used = used }
    }

    /// The count for the conversation about to be opened.
    public static func remembered(_ r: Remembered?, for c: ConversationInfo?) -> ConversationInfo? {
        // By its id, the file's name: the folder can be spelled two ways.
        guard var c, let r, (r.path as NSString).lastPathComponent == (c.path as NSString).lastPathComponent else { return c }
        c.summaries = r.count
        return c
    }

    /// Whether a desk that isn't running needs counting: never counted, or
    /// used since (from a terminal, or while Coldfall was closed).
    /// One with no conversation is looked at again after a day.
    public static func needsCount(_ r: Remembered?, now: Date = Date()) -> Bool {
        guard let r else { return true }
        guard let at = (try? FileManager.default.attributesOfItem(atPath: r.path))?[.modificationDate] as? Date else { return now.timeIntervalSince1970 - r.used > 86_400 }
        return at.timeIntervalSince1970 > r.used + 60
    }

    /// Count a desk that isn't running. Nil when it has no conversation.
    public static func count(closed d: Desk, root: String = Resume.claudeProjectsRoot, now: Date = Date()) -> Remembered? {
        guard let c = Reopen.claude(d, root: root) else { return nil }
        return Remembered(path: c.path, count: Reader().count(c.path, now: c.lastUsed.timeIntervalSince1970), used: c.lastUsed.timeIntervalSince1970)
    }

    // As Claude writes the record. The same words quoted inside a message
    // have their quotes escaped, so they don't match.
    static let mark = Data(#""subtype":"compact_boundary""#.utf8)
    private static let stamp = Data(#""timestamp":""#.utf8)

    /// Where to start in a file not seen before: stepping back from the
    /// end until a record older than `before`.
    static func start(_ fh: FileHandle, size: UInt64, before: Double, block: Int) -> UInt64 {
        var at = size
        while at > 0 {
            let step = min(at, UInt64(block) * 4)
            at -= step
            try? fh.seek(toOffset: at)
            guard let head = try? fh.read(upToCount: Int(min(step, 1 << 20))),
                  let r = head.range(of: stamp),
                  let q = head[r.upperBound...].firstIndex(of: 0x22),
                  let t = Usage.iso(String(decoding: head[r.upperBound..<q], as: UTF8.self)) else { continue }
            if t.timeIntervalSince1970 < before { return at }
        }
        return 0
    }

    /// Counts the summaries in conversations, reading only what each file
    /// gained. The first look at a file starts about a week back, not at its
    /// beginning: these run to a gigabyte.
    public final class Reader {
        private struct Seen { var offset: UInt64; var times: [Double] }
        private var seen: [String: Seen] = [:]
        private let block: Int
        public init(block: Int = 8 << 20) { self.block = max(block, 1024) }


        /// How many summaries `path` had in the week before `now`.
        public func count(_ path: String, now: Double = Date().timeIntervalSince1970) -> Int {
            guard let fh = FileHandle(forReadingAtPath: path) else { seen[path] = nil; return 0 }
            defer { try? fh.close() }
            let size = (try? fh.seekToEnd()) ?? 0
            var s = seen[path] ?? Seen(offset: WrapNote.start(fh, size: size, before: now - window, block: block), times: [])
            if size < s.offset { s = Seen(offset: 0, times: []) }      // rewritten
            try? fh.seek(toOffset: s.offset)
            var carry = Data(), more = true
            while more {
                more = autoreleasepool {
                    guard let got = try? fh.read(upToCount: block), !got.isEmpty else { return false }
                    carry.append(got)
                    // Whole lines only; the last waits until it is finished.
                    guard let end = carry.lastIndex(of: 0x0A) else { return true }
                    let whole = carry[carry.startIndex...end]
                    var from = whole.startIndex
                    while let r = whole.range(of: WrapNote.mark, in: from..<whole.endIndex) {
                        let a = whole[whole.startIndex..<r.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? whole.startIndex
                        let b = whole[r.upperBound...].firstIndex(of: 0x0A) ?? whole.endIndex
                        if let o = try? JSONSerialization.jsonObject(with: whole[a..<b]) as? [String: Any],
                           o["subtype"] as? String == "compact_boundary",
                           let t = (o["timestamp"] as? String).flatMap(Usage.iso) { s.times.append(t.timeIntervalSince1970) }
                        from = b
                    }
                    s.offset += UInt64(whole.count)
                    carry = Data(carry[(end + 1)...])
                    return true
                }
            }
            s.times.removeAll { $0 < now - WrapNote.window }
            seen[path] = s
            return s.times.filter { $0 <= now + 60 }.count
        }

        /// Forget conversations no desk is in any more.
        public func keep(_ live: Set<String>) { seen = seen.filter { live.contains($0.key) } }

        private var window: TimeInterval { WrapNote.window }
    }
}
