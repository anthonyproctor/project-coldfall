// Where the app starts. The Controller is in Controller.swift.

import AppKit
import ColdfallCore

MainActor.assumeIsolated {
    // Move state from the old Deskwork paths BEFORE anything else runs.
    //
    // It cannot live in applicationDidFinishLaunching: Controller's stored
    // properties (UIState among them) load the moment it is constructed, which
    // is earlier. Reading the new path before migration finds nothing, the
    // first save CREATES the new directory, and migration then sees two real
    // directories, reports a conflict and does nothing — so every desk the user
    // had would appear to be gone.
    for (path, outcome) in Migration.runAll() {
        switch outcome {
        case .migrated:        NSLog("Project Coldfall: moved \(path), left a link behind")
        case .conflict:        NSLog("Project Coldfall: both \(path) and its new home exist; left both alone")
        case .failed(let why): NSLog("Project Coldfall: migration problem: \(why)")
        case .nothing, .alreadyDone: break
        }
    }

    let app = NSApplication.shared
    // Before any window exists, so none of them is ever drawn in the wrong
    // appearance first and then repainted.
    Theme.applyGlobally()
    let c = Controller()
    app.delegate = c
    // A bare build gets no Dock icon: see DockIcon in the core.
    app.setActivationPolicy(DockIcon.shows(bundlePath: Bundle.main.bundlePath,
                                           env: ProcessInfo.processInfo.environment) ? .regular : .accessory)
    withExtendedLifetime(c) { app.run() }
}
