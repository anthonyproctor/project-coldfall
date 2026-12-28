// Panes in a desk, and their terminals ending.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    // MARK: - panes

    @objc func splitRight() { addPane(vertical: true) }
    @objc func splitDown()  { addPane(vertical: false) }

    /// A desk keeps one axis. The first split chooses it; a later split in the
    /// other direction joins the existing one rather than nesting, and says so
    /// once instead of silently doing something else than the menu promised.
    func addPane(vertical: Bool) {
        guard let s = activeSession else { return }
        if s.panes.count > 1 && s.isVertical != vertical && !warnedAboutAxis {
            warnedAboutAxis = true
            let a = NSAlert()
            a.messageText = "This desk is already split \(s.isVertical ? "into columns" : "into rows")"
            a.informativeText = "Panes in a desk share one axis, so this one joins the "
                + "existing split instead of nesting inside a pane.\n\n"
                + "Nested splits are on the roadmap if people want them."
            a.addButton(withTitle: "OK")
            a.runModal()
        }
        guard s.split(vertical: vertical) != nil else {
            NSSound.beep(); return          // four panes is the ceiling
        }
        updateTermHeader()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }

    /// Closing a pane kills its process. For a shell that costs nothing; for the
    /// agent it throws away a session that may have been running for hours, so
    /// that one asks.
    @objc func closePane() {
        // cmd-w closes the innermost thing, the way every terminal does it: the
        // pane if there is more than one, otherwise the window. Beeping here
        // instead would quietly take cmd-w away from closing the window at all.
        // The second desk's only pane: off the screen, still running.
        if slots.count > 1, let v = visible, v.panes.count < 2 { closeBeside(); return }
        guard let s = activeSession, s.panes.count > 1 else {
            window.performClose(nil); return
        }
        if s.focusedPane.isAgent {
            let a = NSAlert()
            a.messageText = "Close the agent pane?"
            a.informativeText = "This is \(s.desk.name)'s own session, not a shell. "
                + "Closing it ends the agent and loses its context. The other panes stay."
            a.addButton(withTitle: "Close Agent")
            a.addButton(withTitle: "Cancel")
            a.buttons.first?.hasDestructiveAction = true
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        _ = s.closeFocused()
        updateTermHeader()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }

    /// One pane filling the desk; again to bring the others back.
    @objc func zoomPane() {
        guard let s = activeSession else { return }
        s.toggleZoom()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }
    @objc func nextPane() { cyclePane(1) }
    @objc func prevPane() { cyclePane(-1) }
    func cyclePane(_ d: Int) {
        guard let s = activeSession, s.panes.count > 1 else { return }
        s.cycleFocus(d)
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }

    /// Clicking a pane focuses it. SwiftTerm takes first responder itself, so
    /// this only has to keep the ring in step with where the keystrokes go.
    func watchPaneClicks() {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] ev in
            guard let self, ev.window === self.window else { return ev }
            let pt = ev.locationInWindow
            for s in self.onScreen {
                for (i, p) in s.panes.enumerated()
                where p.box.superview != nil
                    && p.box.convert(p.box.bounds, to: nil).contains(pt) {
                    if s.panes.count > 1 { s.focus(i) }
                    // With several desks on screen, the one clicked has the
                    // keys, and the list and the tabs follow it.
                    if s !== self.visible, let k = self.slotIndex(of: s) { self.focusSlot(k, takeKeys: false) }
                    return ev
                }
            }
            return ev
        }
    }

    // LocalProcessTerminalViewDelegate
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    /// An agent's terminal title is its own word for what it is working on.
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard let s = sessions.values.first(where: { $0.agent.view === source && !$0.agentGone }) else { return }
        s.title = DeskDetail.title(title, desk: s.desk.name, runtime: s.desk.runtime)
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { paneExited(source) }

    /// A pane's program ended, whichever terminal drew it.
    func paneExited(_ source: NSView) {
        // A desk exiting is not the app exiting, and a PANE exiting is not the
        // desk exiting. Typing `exit` in a shell pane should close that pane and
        // leave the agent next to it untouched.
        guard let entry = sessions.first(where: { s in
            s.value.panes.contains(where: { $0.terminal.view === source })
        }) else { return }

        if entry.value.panes.count > 1 {
            // The agent pane going leaves a shell that must not be mistaken
            // for the agent by Wrap Up or "run this in the desk".
            if entry.value.panes.first?.terminal.view === source { entry.value.agentGone = true }
            entry.value.drop(view: source)
            if entry.value === visible {
                updateTermHeader()
                window.makeFirstResponder(entry.value.focusedPane.terminal.view)
            }
            return
        }
        if slots.count > 1, let k = slotIndex(of: entry.value) { closeSlot(k) }
        sessions.removeValue(forKey: entry.key)
    }
}
