// Noticing that a question was answered somewhere Coldfall didn't see.
//
// A desk says it needs you on its agent's word (the done hook), and the mark
// comes off when you answer in the desk, when the turn ends, or when the
// agent says it is working again. Claude Code never says that last part. So
// an answer that reached it some other way (from Claude's own phone app, by a
// click, or its auto mode allowing the thing itself) left the desk saying
// "needs you" while it worked, until the turn ended.
//
// Claude keeps a word for this: "waiting" in its session file for exactly as
// long as a question is up, a helper agent's included, and "busy" or "idle"
// again the moment it is settled (watched on 2.1.358, 2026-12-27). That is
// asked first. It is the only thing that settles a helper's question while
// the main conversation waits on its helpers: nothing new is written there,
// and a desk said "needs you" for as long as the helpers ran.
//
// Without it, Claude's record of the conversation does. The model is only
// asked again once every pending tool has its answer, so a reply from it
// dated after the question means the question is behind it. Reading a file
// on this Mac; nothing is sent.

import Foundation

public enum MovedOn {
    /// A reply this soon after the mark is the one that led to the question.
    public static let margin: TimeInterval = 1

    /// What Claude says it is doing, and since when.
    public struct Status: Equatable {
        public let state: String, at: Double
        public init(state: String, at: Double) { self.state = state; self.at = at }
    }

    /// That, for the live session of this name. Nil when its Claude is too
    /// old to say.
    public static func status(named title: String, root: String = Helpers.sessionsRoot,
                              alive: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> Status? {
        var best: (at: Double, status: Status?)?
        for f in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] where f.hasSuffix(".json") {
            guard let d = FileManager.default.contents(atPath: (root as NSString).appendingPathComponent(f)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["name"] as? String == title,
                  let pid = (o["pid"] as? NSNumber)?.int32Value, alive(pid) else { continue }
            let at = (o["updatedAt"] as? NSNumber)?.doubleValue ?? 0
            guard at > best?.at ?? -1 else { continue }
            let since = (o["statusUpdatedAt"] as? NSNumber)?.doubleValue
            best = (at, (o["status"] as? String).flatMap { s in since.map { Status(state: s, at: $0 / 1000) } })
        }
        return best?.status
    }

    /// Whether that puts the question behind it: it isn't waiting, and either
    /// changed its mind since the question or never said it was.
    public static func settled(_ s: Status?, since: Date, now: Date = Date()) -> Bool {
        guard let s, s.state != "waiting" else { return false }
        let age = now.timeIntervalSince(since)
        return age >= 1 && s.at > since.timeIntervalSince1970 || age >= 5
    }

    /// How long a question is up before it is announced. Auto mode and other
    /// devices settle some within seconds, and those are nobody's to answer.
    public static let hold: TimeInterval = 6
    public static func holdsAlert(asked: Date?, now: Date = Date()) -> Bool {
        asked.map { now.timeIntervalSince($0) < hold } ?? false
    }

    /// Whether the end of a Claude conversation holds a reply of the model's
    /// own (not a helper agent's) dated after `since`.
    public static func claude(tail: String, since: Date) -> Bool {
        let after = since.addingTimeInterval(margin)
        for line in tail.split(separator: "\n").reversed() {
            guard line.contains("\"assistant\""), let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["type"] as? String == "assistant", o["isSidechain"] as? Bool != true,
                  let t = (o["timestamp"] as? String).flatMap(date) else { continue }
            // Newest first: the first reply found decides.
            return t > after
        }
        return false
    }

    /// The same, from the file: only read when it changed after the question.
    public static func claude(path: String, since: Date, bytes: Int = 262_144) -> Bool {
        guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              m > since.addingTimeInterval(margin), let text = tail(of: path, bytes: bytes) else { return false }
        return claude(tail: text, since: since)
    }

    /// The last `bytes` of a file as text. A line cut in half at the front
    /// doesn't parse and is skipped by the reader.
    public static func tail(of path: String, bytes: Int) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        guard let data = try? fh.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// Whether to take the mark off: the conversation went on, and the desk's
    /// screen is no longer showing choices. (A helper agent running in the
    /// background can ask while the main conversation carries on; its
    /// question is still on the screen, and still yours to answer.)
    public static func clears(wentOn: Bool, screen: String) -> Bool {
        wentOn && Prompt.parse(screen: screen) == nil
    }
}
