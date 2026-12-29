// `coldfall-cli restart <desk>…`: Restart Desk by asking, once each is idle.
//
// Restarting ends what a desk is in the middle of, and there is nobody at a
// dialog to say so. So this one never does it now: it asks, and Coldfall
// restarts the desk when it has been quiet for two minutes with nothing going
// on in it (the checks the update window's own restarts use, and helpers).
// The conversation picks up where it was.
//
// Typed in a terminal that isn't a desk, it is the person asking. A desk may
// ask for itself, for desks that let it close them (`close_from`), and for any
// when it may update Coldfall (`can_update`).

import Foundation

public enum RestartDesk {
    /// How the desk looks to the app.
    public struct State: Equatable {
        public var working, blocked, draft, wrapping, jobs, helpers: Bool
        public var quiet, sinceKey: TimeInterval
        public init(working: Bool = false, blocked: Bool = false, draft: Bool = false, wrapping: Bool = false, jobs: Bool = false, helpers: Bool = false,
                    quiet: TimeInterval = .infinity, sinceKey: TimeInterval = .infinity) {
            self.working = working; self.blocked = blocked; self.draft = draft; self.wrapping = wrapping
            self.jobs = jobs; self.helpers = helpers; self.quiet = quiet; self.sinceKey = sinceKey
        }
    }

    /// What it is waiting for, or nil when it can be restarted.
    public static func waiting(_ s: State) -> String? {
        if s.working { return "it's working" }
        if s.blocked { return "it's waiting on a question for you" }
        if s.wrapping { return "it's wrapping up" }
        if s.draft { return "something is half typed in it" }
        if s.helpers { return "a helper it started is still working" }
        if s.jobs { return "a command it started is still running" }
        if min(s.quiet, s.sinceKey) < LocalNetwork.quiet { return "it has to be quiet for two minutes" }
        return nil
    }

    public static func allowed(_ d: Desk, caller: String?, desks: [Desk]) -> Bool {
        guard let caller else { return true }
        return CloseDesk.isSelf(caller, d) || (d.closeFrom ?? CloseDesk.defaultFrom).contains(caller) || UpdateAsk.allowed(caller, desks: desks)
    }

    /// Put it on the list (`.restarting`), or why not.
    public static func decide(_ name: String, caller: String?, desks: [Desk], running: Bool, asked: Bool, cancel: Bool = false) -> RemoteOpen.Answer {
        if let no = RemoteOpen.unknownOrHidden(name, names: desks.map(\.name), hidden: Set(desks.filter(\.hidden).map(\.name))) { return no }
        guard let d = desks.first(where: { $0.name == name }) else { return .init(.unknownDesk, "There's no desk called \"\(name)\".") }
        guard allowed(d, caller: caller, desks: desks) else {
            return .init(.notAllowed, "Not restarted: \(caller ?? "this desk") may not restart \(name). close_from in \(name)'s desks.toml entry, or can_update in its own, allows it.")
        }
        if cancel { return asked ? .init(.cleared, "\(name) won't be restarted.") : .init(.cleared, "\(name) wasn't going to be restarted.") }
        guard running else { return .init(.notRunning, "\(name) isn't running. `coldfall-cli open \(name)` starts it.") }
        guard d.host == nil, d.runtime != "shell", d.resumesItself || d.fresh != nil else {
            return .init(.notAnAgent, "\(name) may not come back where it was, so it isn't restarted this way. Use Stop in Coldfall.")
        }
        return .init(.restarting, asked ? "\(name) is already waiting to be restarted." : "\(name) restarts once it's idle.")
    }

    public static func lateNotice(_ desk: String) -> String { "\(desk) wasn't restarted: it was never idle for two minutes in the last 12 hours." }
}
