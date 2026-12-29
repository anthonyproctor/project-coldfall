// Coldfall Desks: starts each held desk's holder, and stays while any runs.
// See Keeper in ColdfallCore for the why. Opened by Coldfall with `--root`.
// It shares Coldfall's identifier, so macOS may open it when something asks
// for Coldfall by that (a shortcut, a script): then it opens Coldfall.
import AppKit
import ColdfallCore

let here = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).deletingLastPathComponent()
let holder = here.appendingPathComponent("coldfall-holder").path
/// The folder the copies are kept in: <keeper>/app-x/Coldfall Desks.app/Contents/MacOS.
var home = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path

func openColdfall(then done: @escaping () -> Void = {}) {
    guard let p = Keeper.appPath(in: home) else { return done() }
    let c = NSWorkspace.OpenConfiguration()
    // Its own instance only when none is running: with one identifier for
    // both, macOS would otherwise count this one.
    c.createsNewApplicationInstance = !NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == p }
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: p), configuration: c) { _, _ in done() }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { openColdfall(); return false }
}

// macOS expects an app it opened to check in, so this is one, with nothing to show.
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.prohibited)
if let k = CommandLine.arguments.firstIndex(of: "--root"), k + 1 < CommandLine.arguments.count {
    Holder.root = CommandLine.arguments[k + 1]
    home = Keeper.dir()
    Thread.detachNewThread {
        Keeper.serve { a in
            Holder.launch(holder: holder, desk: a.desk ?? "", program: a.program ?? [], env: a.env ?? [:], cwd: a.cwd)
        }
        exit(0)
    }
} else {
    DispatchQueue.main.async { openColdfall { exit(0) } }
}
app.run()
