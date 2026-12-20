import Foundation

/// Whether a held desk has lost the local network.
///
/// macOS lets a program reach devices on the home network (adb to a TV box,
/// a Pi, a printer) through the app responsible for it: for every desk, the
/// Coldfall that started it. A held desk outlives that Coldfall, and once it
/// has exited (a quit with Keep Running, an Update, a crash) the desk's
/// programs that aren't Apple's get "No route to host" on the local network,
/// and a new Coldfall doesn't give it back. Only starting the desk again does.
/// Tried 2026-12-20 on a copy of the app: the same desk reached the router
/// until its Coldfall was killed, then never again, relaunch or not. The
/// internet and Apple's own programs (ssh, ping, curl) are unaffected.
///
/// So a desk is cut off when its held shell answers to another process than
/// the one this Coldfall answers to. That is compared, not this Coldfall's
/// own pid, so a bare build started from a desk's shell (which answers to
/// the Coldfall that desk runs in) doesn't mark every desk.
public enum LocalNetwork {
    private typealias Lookup = @convention(c) (pid_t) -> pid_t
    private static let lookup: Lookup? = {
        guard let h = dlopen(nil, RTLD_NOW),
              let f = dlsym(h, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(f, to: Lookup.self)
    }()

    /// The process macOS holds responsible for `pid`, or nil when that
    /// can't be told (no such process, or no way to ask).
    public static func responsible(for pid: Int32) -> Int32? {
        guard pid > 0, let f = lookup else { return nil }
        let r = f(pid)
        return r > 0 ? r : nil
    }

    /// Whether a desk whose held shell answers to `desk` has lost the local
    /// network, when this Coldfall answers to `app`. Unknown is not cut off:
    /// a wrong "restart" is worse than none.
    public static func cutOff(desk: Int32?, app: Int32?) -> Bool {
        guard let d = desk, let a = app else { return false }
        return d != a
    }

    /// Beside the desk's name.
    public static let note = "no local network"

    /// The tooltip line.
    public static let tip = "This desk was started by a Coldfall that has since quit, so macOS stopped its programs "
        + "reaching devices on your home network (adb, a Pi, a printer). The internet still works. "
        + "Right-click it and choose Restart Desk to get the network back."

    /// The menu entry's line underneath.
    public static let menuSubtitle = "Gets its home network back: macOS cut it off when the Coldfall that started it quit."

    /// The restart question's body; `after` is what starting it again brings back (Resume.afterRestart).
    public static func restartBody(after: String?) -> String {
        "Coldfall quit after this desk started, so macOS stopped its programs reaching devices on your home network. "
            + "Restarting it ends its processes and starts it again with the network back."
            + (after.map { "\n\n" + $0 } ?? "")
    }
}
