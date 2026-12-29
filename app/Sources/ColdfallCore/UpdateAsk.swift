// `coldfall-cli update`: Update and relaunch, without pressing the button.
//
// The button needs someone at an unlocked Mac: nothing can press it while the
// screen is locked. This asks the app to do the same thing itself. There is
// nobody to answer a question, so whatever the window would have asked or
// warned about is a refusal here, and nothing is changed: a desk the relaunch
// would end, an edit not saved, a question open on the Mac.
//
// Typed in a terminal that isn't a desk, it is the person asking. A desk may
// ask only when its desks.toml entry says `can_update = true`.

import Foundation

public enum UpdateAsk {
    /// How things stand in the app, asked at the start and again once built.
    public struct State: Equatable {
        /// Has a source folder to build from.
        public var source: Bool
        /// Desks a relaunch would end (not held).
        public var ends: [String]
        public var unsaved, dialog, updating: Bool
        public init(source: Bool = true, ends: [String] = [], unsaved: Bool = false, dialog: Bool = false, updating: Bool = false) {
            self.source = source; self.ends = ends; self.unsaved = unsaved; self.dialog = dialog; self.updating = updating
        }
    }

    public static func allowed(_ caller: String?, desks: [Desk]) -> Bool {
        guard let caller else { return true }
        return desks.contains { CloseDesk.isSelf(caller, $0) && $0.canUpdate }
    }

    /// What stands in the way, or nil.
    public static func problem(_ s: State) -> String? {
        if !s.ends.isEmpty {
            let n = s.ends.sorted()
            return "it would end \(n.joined(separator: ", ")), which \(n.count == 1 ? "doesn't" : "don't") keep running through an update. Stop \(n.count == 1 ? "it" : "them") first, or use Update Project Coldfall on the Mac"
        }
        if s.unsaved { return "a file edited in the reader isn't saved" }
        if s.dialog { return "Coldfall has a question open on the Mac" }
        return nil
    }

    /// Go ahead (`.updating`), or why not. `check` only looks.
    public static func decide(caller: String?, desks: [Desk], check: Bool, _ s: State) -> RemoteOpen.Answer {
        guard allowed(caller, desks: desks) else {
            return .init(.notAllowed, "Not updated: \(caller ?? "this desk") may not update Coldfall. can_update = true in its desks.toml entry allows it.")
        }
        guard s.source else { return .init(.empty, "This copy of Coldfall has no source folder to build from, so there's nothing to update this way. Download the new version instead.") }
        if s.updating { return .init(.busy, "Coldfall is already updating.") }
        if let p = problem(s) { return .init(.blocked, "Not updated: \(p).") }
        return check ? .init(.cleared, "Nothing is in the way: it can update now, and every running desk keeps running.")
                     : .init(.updating, "Updating Coldfall. Every running desk keeps running.")
    }

    // MARK: how it's going, for the command to follow through the relaunch

    public struct Run: Codable, Equatable {
        public enum Step: String, Codable { case pulling, building, relaunching, failed }
        public var step: Step
        /// Why it failed, in words.
        public var why: String?
        public var time: Double
        /// The version it is updating from, and the app doing it.
        public var from: String
        public var pid: Int32
        public init(_ step: Step, why: String? = nil, from: String, pid: Int32 = ProcessInfo.processInfo.processIdentifier, time: Double = Date().timeIntervalSince1970) {
            self.step = step; self.why = why; self.from = from; self.pid = pid; self.time = time
        }
    }
    static var path: String { (RemoteOpen.root as NSString).appendingPathComponent("update.json") }
    public static func write(_ r: Run) {
        try? FileManager.default.createDirectory(atPath: RemoteOpen.root, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(r) { try? d.write(to: URL(fileURLWithPath: path), options: .atomic) }
    }
    public static func last() -> Run? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Run.self, from: $0) }
    }

    public enum Ending: Equatable {
        case done(String), failed(String), going(String)
        public var code: Int32 { switch self { case .done: return 0; case .failed: return 1; case .going: return 3 } }
        public var words: String { switch self { case .done(let s), .failed(let s), .going(let s): return s } }
    }
    /// Closed to relaunch, and nothing came back in this long.
    public static let relaunchLimit: TimeInterval = 90

    /// How an update stands: `now` is the Coldfall answering, if one is.
    public static func ending(_ r: Run, now: (pid: Int32, version: String?)?, at t: Double = Date().timeIntervalSince1970) -> Ending {
        if r.step == .failed { return .failed("Not updated: \(r.why ?? "it failed"). The Coldfall that was running is untouched.") }
        if let now, now.pid != r.pid {
            guard r.step == .relaunching else { return .failed("Coldfall was closed or restarted while it was \(r.step.rawValue), so the update didn't finish.") }
            let v = now.version ?? "an unknown version"
            return .done(v == r.from ? "Coldfall relaunched on the same version, \(v): there was nothing newer." : "Updated from \(r.from) to \(v), and relaunched.")
        }
        if now == nil, r.step != .relaunching { return .failed("Coldfall stopped answering while it was \(r.step.rawValue), so the update didn't finish.") }
        if r.step == .relaunching, t - r.time > relaunchLimit {
            return .failed(now == nil ? "Coldfall closed to relaunch and hasn't come back. Open it on the Mac; held desks are still running."
                                      : "The new version is built, but Coldfall hasn't closed to relaunch. Something on the Mac may be holding it.")
        }
        return .going(r.step == .relaunching ? "Coldfall is relaunching." : "Coldfall is still \(r.step.rawValue).")
    }

    /// The end of what a failed step printed, short enough to pass on.
    public static func reason(_ step: String, code: Int32, output: [String]) -> String {
        let tail = output.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(3).joined(separator: " / ")
        return "\(step) failed (exit \(code))" + (tail.isEmpty ? "" : ": " + (tail.count > 400 ? "…" + tail.suffix(400) : tail))
    }
}
