import Foundation

/// Wrap Up & Stop, in one click: the desk saves what matters to its notes,
/// says so, and is stopped.
///
/// It used to send a line and then ask, six quiet seconds later, whether the
/// desk looked done. An agent is quiet for longer than that in the middle of
/// its work, and also when it waits for permission to write the very notes
/// it was asked for, so the person had to look and click again. Now the desk
/// has to say it, in its own reply, with a code made up for this wrap-up:
///
///     WRAPPED UP k7f2: publish 1.48        saved; stop it, and this comes next
///     STAY OPEN k7f2: a test is running    leave it, and tell the person why
///
/// Read from the conversation's own record, never the screen: the request
/// itself is on the screen, with both lines in it. Silence is never a yes.
/// What can't be settled leaves the desk running and says why.
public enum WrapUp {
    /// Four letters and digits, without the ones that look alike.
    public static func code() -> String {
        String((0..<4).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
    }

    /// What is typed into the desk. One line, and short enough that an agent
    /// takes it as typed and not as a paste.
    public static func prompt(code: String) -> String {
        "I'm done here, so wrap this up. Save what a fresh conversation will need to your memory or notes, the way you normally would: "
            + "decisions, anything I told you, what's still open, and the exact next step. Stop background work you started if that's safe, "
            + "and don't start anything new. Check that the notes really saved. Then end your reply with one line by itself: "
            + "\"WRAPPED UP \(code): \" and the next step in a few words, or \"STAY OPEN \(code): \" and why, "
            + "only if something must keep running or couldn't be saved. A question for me goes in the notes as open; it doesn't keep you open."
    }

    public enum Reply: Equatable {
        case saved(next: String)
        case stay(why: String)
    }

    /// The desk's answer, if the last thing it said ends with one. A line
    /// with anything after it (more work, a tool, another message) isn't the
    /// end of a wrap-up.
    public static func reply(in messages: [Chat.Message], code: String) -> Reply? {
        guard let last = messages.last, last.role == "assistant",
              let raw = last.text.split(whereSeparator: \.isNewline).last(where: { !$0.allSatisfy { " \t`*_-".contains($0) } }) else { return nil }
        let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t*_`>#-\"“”"))
        func after(_ word: String) -> String? {
            let mark = "\(word) \(code)"
            guard line.lowercased().hasPrefix(mark.lowercased()) else { return nil }
            let rest = line.dropFirst(mark.count)
            // "k7f2x" is some other code.
            guard rest.first.map({ !$0.isLetter && !$0.isNumber }) ?? true else { return nil }
            return Notice.clean(String(rest)).trimmingCharacters(in: CharacterSet(charactersIn: " :*_`\"“”-."))
        }
        if let n = after("WRAPPED UP") {
            let none = ["", "none", "nothing", "n/a", "no next step", "nothing left", "nothing open"].contains(n.lowercased())
            return .saved(next: none ? "" : clip(n))
        }
        if let w = after("STAY OPEN") { return .stay(why: clip(w)) }
        return nil
    }

    static func clip(_ s: String) -> String { s.count <= 200 ? s : String(s.prefix(199)) + "…" }

    /// How a wrap-up stands, looked at every second.
    public struct Facts {
        public var reply: Reply?
        /// How long that reply has been the last word. A hook can send an
        /// agent back to work the moment it stops.
        public var replyFor: TimeInterval
        /// How long the screen has been still.
        public var quiet: TimeInterval
        /// The agent reported this turn over (nil: it doesn't report).
        public var turnOver: Bool?
        public var blocked: Bool, draft: Bool
        /// Something else was sent to the desk since.
        public var carriedOn: Bool
        public var agentGone: Bool
        public var elapsed: TimeInterval
        public init(reply: Reply? = nil, replyFor: TimeInterval = 0, quiet: TimeInterval = 0, turnOver: Bool? = nil, blocked: Bool = false,
                    draft: Bool = false, carriedOn: Bool = false, agentGone: Bool = false, elapsed: TimeInterval = 0) {
            self.reply = reply; self.replyFor = replyFor; self.quiet = quiet; self.turnOver = turnOver; self.blocked = blocked
            self.draft = draft; self.carriedOn = carriedOn; self.agentGone = agentGone; self.elapsed = elapsed
        }
    }

    public enum Step: Equatable {
        case wait
        case stop(next: String)
        case stay(Why)
    }

    public enum Why: Equatable {
        /// Its own reason.
        case said(String)
        /// It finished and never confirmed.
        case unconfirmed
        case agentGone, tooLong
        /// You, or another desk, sent it something else.
        case carriedOn
    }

    public static let settle: TimeInterval = 4
    /// Finished, still and no answer: a desk waiting on its own helpers is
    /// this quiet for a while and then goes on.
    public static let giveUp: TimeInterval = 90
    public static let longest: TimeInterval = 30 * 60

    public static func step(_ f: Facts) -> Step {
        if f.carriedOn { return .stay(.carriedOn) }
        if f.agentGone { return .stay(.agentGone) }
        // Asking permission to write its notes, say. Its row shows that, and
        // answering it carries on.
        if f.blocked { return f.elapsed >= longest ? .stay(.tooLong) : .wait }
        let over = f.turnOver ?? (f.quiet >= settle)
        if let r = f.reply, over, f.replyFor >= settle {
            switch r {
            case .stay(let why): return .stay(.said(why))
            // Never out from under something half typed.
            case .saved(let next): if !f.draft { return .stop(next: next) }
            }
        }
        if f.reply == nil, over, f.quiet >= giveUp, f.elapsed >= giveUp { return .stay(.unconfirmed) }
        return f.elapsed >= longest ? .stay(.tooLong) : .wait
    }

    public static func stayed(_ desk: String) -> String { "\(desk) stayed open:" }

    /// Needs You, for a desk that stayed open. Nil when you sent it on yourself.
    public static func notice(desk: String, _ why: Why) -> String? {
        switch why {
        case .said(let w): return stayed(desk) + " " + (w.isEmpty ? "it said to, without saying why." : w)
        case .unconfirmed: return stayed(desk) + " it finished without confirming that its notes were saved."
        case .agentGone: return stayed(desk) + " its agent exited before confirming that its notes were saved."
        case .tooLong: return stayed(desk) + " it was still wrapping up after half an hour."
        case .carriedOn: return nil
        }
    }

    // On the desk's row.
    public static let working = "wrapping up…"
    public static let done = "wrapped up"

    /// Typed into the fresh conversation, for you to send or change.
    public static func pickUp(next: String) -> String { "Read your notes and pick up where we left off. Next: \(next)" }

    /// Wrap Up, with something that looks half typed in the desk.
    public static func halfTyped(desk: String) -> (title: String, body: String) {
        ("Is something half typed in \(desk)?",
         "You typed there in the last minute and haven't sent it. If its box is empty, Wrap Up Anyway. If it isn't, "
            + "what's in it would be sent along with the request.")
    }

    /// Stop, pressed on a desk that is wrapping up.
    public static func stopping(desk: String) -> (title: String, body: String) {
        ("\(desk) is wrapping up",
         "It's saving its notes, and stops by itself once it confirms they're saved. Stop Now ends it as it is; "
            + "its conversation is kept either way.")
    }
}
