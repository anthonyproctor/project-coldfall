// `coldfall-cli close`: a desk closed by asking an agent.
//
// "Close yourself", said to a desk from the Mac or from the Claude app on a
// phone, or "close deals", said to the hub. It is Wrap Up & Stop without the
// click: the desk saves its notes, says so, and only then is stopped (WrapUp).
// Nothing here stops a desk by itself, and nothing closes one for being idle.
//
// A desk may always close itself. Closing another is for the desks its
// `close_from` names, the hub unless it says otherwise, as with `wake_from`.
// Typed in a terminal that isn't a desk, it is the person asking.

import Foundation

public enum CloseDesk {
    public static let defaultFrom = ["hub"]

    /// How the desk looks to the app when it's asked.
    public struct State: Equatable {
        public var running, agent, blocked, draft, working, wrapping: Bool
        /// Whether it can start a clean conversation afterwards, which
        /// wrapping up is for (Reopen.offersWrapUp).
        public var wraps: Bool
        public init(running: Bool, agent: Bool = true, blocked: Bool = false, draft: Bool = false, working: Bool = false, wrapping: Bool = false, wraps: Bool = true) {
            self.running = running; self.agent = agent; self.blocked = blocked; self.draft = draft
            self.working = working; self.wrapping = wrapping; self.wraps = wraps
        }
    }

    /// Whether `caller` is this desk. A script may call itself what its
    /// conversation is titled ("money") where the desk is "cpa".
    public static func isSelf(_ caller: String?, _ d: Desk) -> Bool { caller != nil && (caller == d.name || caller == Reopen.title(of: d)) }

    /// The desk an agent means by itself.
    public static func own(_ caller: String?, in desks: [Desk]) -> Desk? {
        desks.first { $0.name == caller } ?? desks.first { isSelf(caller, $0) }
    }

    /// Go ahead (`.closing`), or why not. Refusing never touches the desk.
    public static func decide(_ d: Desk, caller: String?, _ s: State) -> RemoteOpen.Answer {
        let me = isSelf(caller, d), n = d.name
        let from = d.closeFrom ?? defaultFrom
        if let caller, !me, !from.contains(caller) {
            return .init(.notAllowed, "Not closed: only \(from.isEmpty ? n + " itself" : from.joined(separator: ", ") + " or " + n + " itself") may close \(n). close_from in its desks.toml entry changes that.")
        }
        guard s.running else { return .init(.notRunning, "\(n) isn't running.") }
        if s.wrapping { return .init(.closing, "\(n) is already wrapping up. It stops by itself once its notes are saved.") }
        guard s.agent else { return .init(.notAnAgent, "\(n)'s agent isn't running, only a shell, so there are no notes to save. Stop it in Coldfall.") }
        guard s.wraps else { return .init(.notAnAgent, "\(n) can't be wrapped up: that works for Claude desks on this Mac that can start fresh. Stop it in Coldfall.") }
        if me {
            return .init(.closing, "Finish your reply now and start nothing new. When it ends, Coldfall asks you to wrap up, and stops this desk once you confirm your notes are saved.")
        }
        if s.blocked { return .init(.blocked, "Not closed: \(n) is waiting on a question for you. Answer it first.") }
        if s.working { return .init(.busy, "Not closed: \(n) is working. Ask again when it's done.") }
        if s.draft { return .init(.draft, "Not closed: something is half typed in \(n).") }
        return .init(.closing, "Asked \(n) to save its notes. It stops once it confirms they're saved.")
    }

    /// A desk that asked to close itself, looked at every second.
    public enum Step: Equatable { case wait, wrapUp, drop, late }
    /// Without a word from the agent that its turn is over, this still.
    public static let still: TimeInterval = 10
    public static let longest: TimeInterval = 15 * 60

    /// `turnOver`: the agent reported its turn over since it asked (nil: it
    /// doesn't report). Its reply is finished before anything is typed.
    public static func step(elapsed: TimeInterval, turnOver: Bool?, quiet: TimeInterval, blocked: Bool, draft: Bool, agentGone: Bool) -> Step {
        if agentGone { return .drop }
        if !blocked, !draft, turnOver.map({ $0 && quiet >= 1 }) ?? (quiet >= still) { return .wrapUp }
        return elapsed >= longest ? .late : .wait
    }

    public static func lateNotice(_ desk: String) -> String { WrapUp.stayed(desk) + " you asked it to close, and its reply never finished." }

    // MARK: what the command says at the end

    public enum Ending: Equatable {
        case closed(String), stayed(String), waiting
        public var code: Int32 { switch self { case .closed: return 0; case .stayed: return 2; case .waiting: return 3 } }
    }

    /// How a close stands, from what the app writes down. `seen` is whether
    /// it was wrapping up at an earlier look.
    public static func ending(_ desk: String, since: Double, running: Bool, wrapping: Bool, seen: Bool, wrappedAt: Double?, next: String?, notice: (text: String, time: Double)?) -> Ending {
        if let at = wrappedAt, at >= since { return .closed("\(desk) saved its notes and stopped." + (next.map { " Next: \($0)" } ?? "")) }
        if let n = notice, n.time >= since, n.text.hasPrefix(WrapUp.stayed(desk)) { return .stayed(n.text) }
        if !running { return .closed("\(desk) was stopped before it confirmed its notes were saved.") }
        if seen, !wrapping { return .stayed(WrapUp.stayed(desk) + " something else was sent to it while it was wrapping up.") }
        return .waiting
    }
}
