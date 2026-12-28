// Closing the window and quitting.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// Only once the main window itself was closed. macOS also asks when a
    /// small panel goes away while that window is hidden or minimized, and
    /// answering yes then quit Coldfall from under its desks.
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool {
        guard mainClosed else { return false }
        ExitLog.note("the last window closed: quitting follows")
        return true
    }

    /// The question itself, apart so a snapshot can draw it.
    func quitAlert(_ held: [String]) -> NSAlert {
        let t = QuitPrompt.text(desks: held)
        let alert = NSAlert()
        alert.messageText = t.title
        alert.informativeText = t.body
        alert.addButton(withTitle: t.keep)
        alert.addButton(withTitle: t.end)
        alert.addButton(withTitle: "Cancel")
        alert.buttons[2].keyEquivalent = "\u{1b}"
        return alert
    }

    /// Quitting with held desks running asks whether they keep going. Keep
    /// is the default: it's the point of holding them. Nothing to ask when
    /// no desk is held, or when an update is relaunching Coldfall, which
    /// keeps them.
    func applicationWillTerminate(_ n: Notification) { quittingNow = true; remote.stop() }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        // A file edited in the reader and not saved: asked about first.
        if reader.hasUnsavedEdits, !SelfUpdate.relaunching {
            if !reader.settleEdits() { ExitLog.note("quit cancelled: changes not saved in the reader"); return .terminateCancel }
        }
        let held = desks.map(\.name).filter { n in
            guard let s = sessions[n], s.started, s.isHeld else { return false }
            return Holder.isHeld(desk: n)
        }
        guard !held.isEmpty, !SelfUpdate.relaunching else {
            ExitLog.leaving(SelfUpdate.relaunching ? "quit to relaunch after an update" : "quit, no held desks to ask about")
            return .terminateNow
        }
        ExitLog.note("quit asked for, \(held.count) held desks: showing the keep or end question")
        switch quitAlert(held).runModal() {
        case .alertFirstButtonReturn:
            ExitLog.leaving("quit: desks kept running")
            return .terminateNow
        case .alertSecondButtonReturn:
            ExitLog.leaving("quit: \(held.count) held desks ended, by the answer to the question")
            for n in held { Holder.end(desk: n) }
            // Ended on purpose: nothing to offer back next time.
            ui.runningDesks.removeAll { held.contains($0) }
            ui.save()
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}
