// Settings, Welcome, updates, desks.toml and the theme.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// The changelog lives in the repo, so the app and GitHub read one file.
    /// What Coldfall would leave behind, and an offer to remove it. Nothing
    /// here touches the agents: that is the first thing the alert says.
    @objc func openUninstall() {
        let items = Uninstall.items()
        let recorders = Uninstall.settingsFiles(desks: desks).filter { Limits.recorderInstalledAt($0) }

        let a = NSAlert()
        a.messageText = "Remove Project Coldfall's files?"
        let doneOn = DoneSignal.isInstalled, guardOn = EditGuard.installedAnywhere(desks: desks), rulesOn = KeptRules.installedAnywhere(desks: desks)
        let body = Uninstall.summary(items: items, recorders: recorders, doneHook: doneOn, editGuard: guardOn, keptRules: rulesOn)
        a.informativeText = body
        if items.isEmpty && recorders.isEmpty && !doneOn && !guardOn && !rulesOn {
            a.addButton(withTitle: "OK")
            a.runModal(); return
        }
        a.addButton(withTitle: "Delete These Files")
        a.addButton(withTitle: "Cancel")
        // Return must never delete. NSAlert makes the first button the
        // default, so a habitual Return would have wiped everything; Cancel
        // takes Return (and Escape), and deleting needs a deliberate click.
        a.buttons[0].hasDestructiveAction = true
        a.buttons[0].keyEquivalent = ""
        a.buttons[1].keyEquivalent = "\r"
        guard a.runModal() == .alertFirstButtonReturn else { return }

        let log = Uninstall.removeEverything(desks: desks)
        let done = NSAlert()
        done.messageText = "Removed"
        done.informativeText = log.joined(separator: "\n")
            + "\n\nQuit Project Coldfall and drag it to the Trash to finish. "
            + "Your agents are as they were."
        done.runModal()
    }

    @objc func openChangelog() {
        NSWorkspace.shared.open(URL(string: "https://github.com/anthonyproctor/project-coldfall/blob/main/CHANGELOG.md")!)
    }
    /// The rules kept from corrections (KeptRules), in the reader to read or change.
    @objc func openKeptRules() {
        if !FileManager.default.fileExists(atPath: KeptRules.path) { KeptRules.start() }
        openReader(URL(fileURLWithPath: KeptRules.path))
    }
    @objc func openUpdate() {
        guard let root = SelfUpdate.sourceRoot else {
            let a = NSAlert()
            a.messageText = "This build has no source to update from"
            a.informativeText = "Project Coldfall records where it was built from when you run "
                + "scripts/build-app.sh. This bundle has no such record, or the source has moved, "
                + "so there is nothing to rebuild."
            a.runModal(); return
        }
        updateWindow = UpdateWindow(root: root)
        updateWindow?.showWindow(nil)
        updateWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func openSettings() {
        settings = SettingsWindow(projectDir: visible?.desk.resolvedCwd
                                  ?? desks.first?.resolvedCwd
                                  ?? FileManager.default.currentDirectoryPath)
        settings?.onSaved = { [weak self] renamed in self?.reloadDesks(renamed: renamed) }
        settings?.onTheme = { [weak self] t in self?.applyThemeSettings(t) }
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func showWelcome() {
        welcome = WelcomeWindow(projectDir: desks.first?.resolvedCwd
                                ?? FileManager.default.currentDirectoryPath)
        welcome?.onFinish = { [weak self] in
            guard let self else { return }
            // A first Welcome may start someone in the simple window.
            if let s = self.welcome?.chosenSimple, s != self.ui.simple { self.ui.simple = s; self.ui.save(); self.toggleSimpleApplied() }
            self.ui.seenWelcome = true
            self.reloadDesks()
        }
        welcome?.showWindow(nil)
        welcome?.window?.makeKeyAndOrderFront(nil)
    }

    /// Config changed under us: rebuild the rail, keep running desks alive.
    /// `renamed` is what Settings knows was renamed; the rest is worked out.
    func reloadDesks(renamed: [String: String] = [:]) {
        var fresh = DeskOrder.grouped(DeskConfig.load())
        guard !fresh.isEmpty else { return }
        // A desk renamed on disk keeps its running terminal: its session,
        // and what the rail knows about it, move to the new name.
        var pinned = false
        for (from, to) in DeskSync.renames(from: desks, to: fresh, known: renamed) {
            // A rename in the file, like one made in the app, keeps the
            // desk's conversation: the transcript is titled with the old name.
            if let i = fresh.firstIndex(where: { $0.name == to }) {
                let r = fresh[i].renamed(from: from, to: to)
                if r.conversation != fresh[i].conversation { fresh[i] = r; pinned = true }
            }
            if let s = sessions.removeValue(forKey: from) {
                sessions[to] = s
                if Holder.rename(from: from, to: to) { s.followRename(to: to) }
            } else { Holder.rename(from: from, to: to) }
            renameDeskState(from: from, to: to)
        }
        for (name, s) in sessions { if let d = fresh.first(where: { $0.name == name }) { s.desk = d } }
        // A desk gone from the file is gone: its processes end, and nothing
        // it left behind (a "needs you", a memory figure) outlives it. Not on
        // the instant, though: an editor that autosaves writes half-typed
        // files, and a `[desk.]` mid-rename read as "gone" used to kill a
        // running agent. The file gets five seconds to settle first; a desk
        // still missing then is ended.
        let gone = sessions.keys.filter { n in !fresh.contains { $0.name == n } }
        if !gone.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self else { return }
                for n in gone where self.deskIndex(n) == nil {
                    if let s = self.sessions[n] { self.endDesk(s.desk) }
                    self.forgetDeskState(n)
                }
            }
        }
        noteRemovedRuntimes(before: desks, after: fresh)
        desks = fresh
        knownConfig = DeskSync.snapshot()
        if pinned { persist() }
        refreshRail()
        // A budget set or changed in the file shows at once.
        if let r = lastReport { applyBudgets(r) }
        if let v = visible {
            window.title = "Project Coldfall — \(v.desk.name)"
            strip.setContext(v.desk.name)
            meter.currentDesk = v.desk.name
            updateTermHeader()
        }
        NotificationCenter.default.post(name: .coldfallDesksReloaded, object: nil)
    }

    /// Save the desk list, unless desks.toml changed on disk since it was
    /// read: then take what's on disk and say so, rather than write the old
    /// list back over someone else's edit.
    @discardableResult
    func persist() -> Bool {
        if let now = DeskSync.snapshot(), let known = knownConfig, now != known {
            reloadDesks()
            let a = NSAlert()
            a.messageText = "desks.toml changed on disk"
            a.informativeText = "Something else edited it just now, so Project Coldfall loaded that version "
                + "instead of saving over it. Your last change wasn't saved; please make it again."
            a.runModal()
            return false
        }
        DeskConfig.write(desks)
        knownConfig = DeskSync.snapshot()
        return true
    }

    /// An edit from outside the app: pick it up, unless it's our own write.
    func watchDeskConfig() {
        knownConfig = DeskSync.snapshot()
        configWatcher.onChange = { [weak self] in
            guard let self, DeskSync.snapshot() != self.knownConfig else { return }
            self.reloadDesks()
        }
        configWatcher.start()
    }
    @objc func openAgents() {
        let dir = visible?.desk.resolvedCwd ?? desks.first?.resolvedCwd
                  ?? FileManager.default.currentDirectoryPath
        agentsPanel = AgentsPanel(projectDir: dir)
        agentsPanel?.onDeskAdded = { [weak self] in self?.reloadDesks() }
        agentsPanel?.onRunInDesk = { [weak self] runtime, cmd in
            self?.runInDesk(runtime: runtime, command: cmd)
        }
        agentsPanel?.showWindow(nil)
        agentsPanel?.window?.makeKeyAndOrderFront(nil)
    }

    /// Open a desk for this runtime and type a command into it. Used to hand
    /// agent creation back to the vendor instead of rebuilding it here.
    func runInDesk(runtime: String, command: String) {
        let idx = DeskConfig.general(for: runtime, in: desks)
        guard let i = idx else {
            let a = NSAlert()
            a.messageText = "No \(runtime) desk to run that in"
            a.informativeText = "Add one in Settings, then try again."
            a.runModal(); return
        }
        if sessions[desks[i].name]?.agentGone == true {
            let a = NSAlert()
            a.messageText = "\(desks[i].name)'s agent has exited"
            a.informativeText = "Only a shell pane is left, so that can't be run there. Stop the desk and start it again."
            a.runModal(); return
        }
        show(i)
        window.makeKeyAndOrderFront(nil)
        // The desk it was meant for, held now: switching desks in the next
        // few seconds must not move the command to another one.
        guard let target = sessions[desks[i].name] else { return }
        let name = desks[i].name
        // Let the CLI finish starting before typing at it, and only type
        // once it's really there: into a bare shell it would run as a command.
        func attempt(_ left: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (left == 8 ? 0.3 : 1.0)) { [weak self] in
                guard let self, self.sessions[name] === target else { return }
                if target.agentAlive() { target.agent.send(text: command + "\n"); return }
                if left > 0 { attempt(left - 1); return }
                let a = NSAlert()
                a.messageText = "\(name)'s agent didn't come up"
                a.informativeText = "Nothing was typed. Start the desk, then try again."
                a.runModal()
            }
        }
        attempt(8)
    }

    /// Last stop on the responder chain for cmd-z. A text view being edited
    /// handles `undo:` itself and this never fires; anywhere else — the tree,
    /// the desk list, a terminal — it means "put that file back".
    @objc func undo(_ sender: Any?) { undoMove() }

    /// Follow the OS light/dark switch when the theme is on "system".
    ///
    /// The terminals are repainted explicitly: SwiftTerm holds its colours as
    /// concrete values rather than semantic ones, so unlike the rest of the UI
    /// it does not follow the appearance on its own.
    func watchSystemAppearance() {
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            guard let self else { return }
            let was = Theme.isDark
            Theme.invalidate()
            guard Theme.isDark != was else { return }
            DispatchQueue.main.async { self.restyleAll() }
        }
    }

    /// Repaint every surface and terminal in the theme now in force.
    func restyleAll() {
        Theme.apply(to: window)
        Theme.paint(rail, Theme.ui.sidebar)
        for sl in slots { Theme.paint(sl.view, Theme.ui.sidebar) }
        Theme.paint(center, Theme.ui.sidebar)
        Theme.paint(readerPane, Theme.ui.editor)
        if let w = readerWindow { Theme.apply(to: w) }
        reader.restyle()
        activity.restyle()
        // Windows that can be open meanwhile: their text follows by itself,
        // their background doesn't.
        settings?.restyle()
        for w in [meterPanel?.window, welcome?.window] { w?.backgroundColor = Theme.ui.editor }
        tabs.restyle()
        for s in sessions.values { s.applyColor() }
        sidebar.restyle()
        tree.restyle()
        meter.restyle()
        strip.restyle()
    }

    /// A theme chosen in Settings: saved with the desks as they are now, and
    /// in force everywhere at once.
    func applyThemeSettings(_ t: DeskConfig.ThemeSettings) {
        DeskConfig.write(desks, theme: t)
        Theme.invalidate()
        Theme.applyGlobally()
        restyleAll()
    }
    @objc func openMeter() {
        if meterPanel == nil { meterPanel = MeterPanel() } else { meterPanel?.reload() }
        meterPanel?.showWindow(nil)
        meterPanel?.window?.makeKeyAndOrderFront(nil)
    }
    @objc func openMailbox() {
        let from = visible?.desk.name ?? "you"
        let cwd = visible?.desk.resolvedCwd ?? NSHomeDirectory()
        if mailPanel == nil { mailPanel = MailboxPanel(cwd: cwd, from: from) }
        mailPanel?.showWindow(nil)
        mailPanel?.window?.makeKeyAndOrderFront(nil)
    }

    /// The simple window's New desk: Welcome's first-desk step, for one more.
    @objc func newDeskFromWelcome() {
        WelcomeWindow.startStep = 2
        showWelcome()
        WelcomeWindow.startStep = 1
    }
}
