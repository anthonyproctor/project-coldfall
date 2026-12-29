// Coldfall Desks: starts each held desk's holder, and stays while any runs.
// See Keeper in ColdfallCore for the why. Opened by Coldfall, never by a
// person: opened by hand it finds nothing held and leaves.
import AppKit
import ColdfallCore

if let k = CommandLine.arguments.firstIndex(of: "--root"), k + 1 < CommandLine.arguments.count {
    Holder.root = CommandLine.arguments[k + 1]
}
let holder = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
    .deletingLastPathComponent().appendingPathComponent("coldfall-holder").path

// macOS expects an app it opened to check in, so this is one, with nothing to show.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Thread.detachNewThread {
    Keeper.serve { a in
        Holder.launch(holder: holder, desk: a.desk ?? "", program: a.program ?? [], env: a.env ?? [:], cwd: a.cwd)
    }
    exit(0)
}
app.run()
