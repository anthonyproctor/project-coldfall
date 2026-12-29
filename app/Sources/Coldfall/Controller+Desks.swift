// Desks: show, start, rename, stop, restart, and go back to.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// Swap which desk is on screen. The others keep running.
    func show(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        // A desk in a window of its own is shown there; one that was in its
        // own window when Coldfall last ran goes back to it.
        if let w = deskWindows[d.name] { w.front(); return }
        if ui.deskWindows[d.name] != nil, !CommandLine.arguments.contains("--snapshot") { popOut(d.name); return }
        // A desk is on screen once: choosing one that is there, in another
        // place, moves the keys to it. Any other takes the place of the desk
        // that has the keys.
        if case .focus(let k) = DeskGrid.place(d.name, onScreen: slots.map { $0.session?.desk.name ?? "" }, key: keySlot),
           k != keySlot {
            focusSlot(k)
            return
        }
        lastVisited[d.name] = Date()
        if !steppingHistory { history.visit(d.name) }
        if ui.sleeping.contains(d.name) { ui.sleeping.removeAll { $0 == d.name }; ui.save() }
        notifier.clear(desk: d.name)
        waitingName = nil
        if ui.lastDesk != d.name { ui.lastDesk = d.name; ui.save() }
        let s = sessions[d.name] ?? {
            let new = DeskSession(desk: d)
            new.processDelegate = self
            sessions[d.name] = new
            return new
        }()

        visible?.container.removeFromSuperview()
        stoppedNote?.removeFromSuperview(); stoppedNote = nil
        s.container.delegate = self
        // A desk opened from the CLI or the phone was sized by frame while
        // it was off screen; on screen it follows its slot, or it keeps
        // that size when the window or its neighbour changes.
        s.container.translatesAutoresizingMaskIntoConstraints = false
        if let old = visible, old !== s { old.setPair(false, key: true) }
        mount(s, in: slots[keySlot])
        if !s.started { checkInventory(d) }
        startOrAsk(s, d)
        if visible !== s { visible?.isVisible = false }
        s.isVisible = true
        visible = s
        syncPairFocus()
        meter.currentDesk = d.name
        // Follow the desk that is on screen.
        watcher.start(root: d.resolvedCwd)
        tree.setRoot(d.resolvedCwd)
        sidebar.select(i)
        window.title = "Project Coldfall — \(d.name)"
        strip.setContext(d.name)
        updateTermHeader()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }

    /// Start a desk, first asking about a big conversation that has sat long
    /// enough for its cache to lapse. Resume is the default and the answer
    /// for everything else: this only ever adds a choice.
    func startOrAsk(_ s: DeskSession, _ d: Desk) {
        guard !s.started, !s.holding, !s.resolving else { return }
        let wrappedAt = ui.wrappedUp[d.name].map { Date(timeIntervalSince1970: $0) }
        // A wrap-up is answered by this start, whichever way it goes.
        let next = ui.wrapNext[d.name] ?? ""
        if wrappedAt != nil { ui.wrappedUp[d.name] = nil; ui.wrapNext[d.name] = nil; ui.save() }
        // Only where Coldfall can actually start it fresh, only if asking is
        // on, and never in a snapshot, which must not block on a dialog.
        guard d.runtime == "claude", d.freshCommand() != nil, ui.offerFreshStart, !d.alwaysResume,
              !CommandLine.arguments.contains("--snapshot") else { s.startIfNeeded(); return }
        s.holding = true
        let summarised = ui.summarised[d.name]
        DispatchQueue.global(qos: .userInitiated).async {
            let convo = WrapNote.remembered(summarised, for: Reopen.claude(d))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                s.holding = false
                // Ended or replaced while we were looking: nothing to start.
                guard self.sessions[d.name] === s else { return }
                guard Reopen.shouldAsk(desk: d, convo, wrapped: wrappedAt != nil,
                                       enabled: self.ui.offerFreshStart) else { s.startIfNeeded(); return }
                let q = Reopen.question(desk: d, convo, wrappedAt: wrappedAt, next: next)
                let a = NSAlert()
                a.messageText = q.title
                a.informativeText = q.body
                // Return presses the first button: picking up where you left
                // off, unless the desk was wrapped up for a clean start.
                let resumeTitle = "Pick Up Where I Left Off", freshTitle = "Start Fresh"
                if q.freshIsDefault {
                    a.addButton(withTitle: freshTitle); a.addButton(withTitle: resumeTitle)
                } else {
                    a.addButton(withTitle: resumeTitle); a.addButton(withTitle: freshTitle)
                }
                a.showsSuppressionButton = true
                a.suppressionButton?.title = "Don't ask for \(d.name); always pick up where I left off"
                let r = a.runModal()
                if a.suppressionButton?.state == .on,
                   let i = self.desks.firstIndex(where: { $0.name == d.name }) {
                    self.desks[i].alwaysResume = true
                    self.persist()
                }
                let fresh = q.freshIsDefault ? r == .alertFirstButtonReturn : r == .alertSecondButtonReturn
                guard fresh, let cmd = d.freshCommand() else {
                    s.startIfNeeded(); return
                }
                // A conversation pinned by id would bring the old one back
                // on the next start; a fresh start means the new one.
                if let i = self.desks.firstIndex(where: { $0.name == d.name }), self.desks[i].session != nil {
                    self.desks[i].session = nil
                    self.persist()
                    s.desk = self.desks[i]
                }
                s.startFresh(cmd)
                if !next.isEmpty { self.typeNext(s, next) }
            }
        }
    }
    @objc func goBack() { stepHistory(-1) }
    @objc func goForward() { stepHistory(1) }
    func stepHistory(_ d: Int) {
        guard let n = history.step(d, exists: { [desks] n in desks.contains { $0.name == n && !$0.hidden } }) else { NSSound.beep(); return }
        steppingHistory = true
        showDesk(named: n)
        steppingHistory = false
    }
    /// Start again the desk you stopped last.
    @objc func reopenStopped() {
        guard let n = closedDesks.reopen(exists: { [desks] n in desks.contains { $0.name == n } },
                                         running: { [sessions] n in sessions[n]?.started == true }),
              let i = deskIndex(n) else { NSSound.beep(); return }
        show(i)
    }

    func showDesk(named name: String) {
        if let i = desks.firstIndex(where: { $0.name == name }) { open(i) }
    }
    /// Removing a desk removes the shortcut. It does NOT delete the agent
    /// definition and it does NOT stop a running session — both said out loud,
    /// because guessing wrong about either would be somebody's bad afternoon.
    ///
    /// Confirmation is graduated on purpose. A desk backed by a discoverable
    /// agent or an ssh host is one click to restore, so demanding typed
    /// confirmation there is friction without risk — and friction people learn
    /// to click through stops protecting them. A desk carrying a hand-written
    /// `command` is not recoverable, so that one asks you to type its name.
    func removeDesk(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        let running = sessions[d.name] != nil
        let recoverable = d.agent != nil || d.command?.hasPrefix("ssh -t ") == true

        var detail = "Removes it from desks.toml. Nothing else is deleted."
        if d.agent != nil {
            detail += "\n\nThe agent definition stays where it is, with its memory. "
                + "Delete that with the vendor's own tooling if you want it gone. "
                + "Project Coldfall will offer this desk back the next time it looks."
        } else if d.command?.hasPrefix("ssh -t ") == true {
            detail += "\n\nThe host stays in ~/.ssh/config, so Project Coldfall will offer it back."
        } else if let c = d.command {
            detail += "\n\nThis desk runs a command you wrote by hand and nothing else knows "
                + "about it, so removing it loses that configuration:\n\n    \(c)"
        }
        if running {
            detail += "\n\nIts session is running, and removing the desk ends it."
        }

        let a = NSAlert()
        a.messageText = "Remove the \(d.name) desk?"
        a.informativeText = detail
        a.addButton(withTitle: "Remove")
        a.addButton(withTitle: "Cancel")

        // Unrecoverable: make them type the name.
        var field: NSTextField? = nil
        if !recoverable {
            a.alertStyle = .critical
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            f.placeholderString = "type \(d.name) to confirm"
            a.accessoryView = f
            field = f
            a.buttons.first?.title = "Remove"
        } else {
            // Nothing typed, so nothing deliberate yet: Return cancels, and
            // removing takes a click on Remove itself.
            a.buttons[0].hasDestructiveAction = true
            a.buttons[0].keyEquivalent = ""
            a.buttons[1].keyEquivalent = "\r"
        }

        guard a.runModal() == .alertFirstButtonReturn else { return }
        if !recoverable {
            let typed = (field?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
            guard typed == d.name else {
                let no = NSAlert()
                no.messageText = "Not removed"
                no.informativeText = typed.isEmpty
                    ? "Nothing was typed, so nothing was changed."
                    : "\"\(typed)\" does not match \"\(d.name)\", so nothing was changed."
                no.runModal()
                return
            }
        }

        guard let i = deskIndex(d.name) else { return }
        let before = desks
        // Ended with it: a removed desk has no row and no Stop, and a held one
        // would otherwise run on unseen, past quitting, until the Mac restarts.
        endDesk(d)
        forgetDeskState(d.name)
        desks.remove(at: i)
        persist()
        noteRemovedRuntimes(before: before, after: desks)
        sidebar.build(desks: desks)
        installMenu()
        if visible?.desk.name == d.name, !desks.isEmpty { open(0) }
        else if let v = visible, let j = desks.firstIndex(where: { $0.name == v.desk.name }) {
            sidebar.select(j)
        }
    }

    /// Rename in place. Only the name changes: a desk that runs a `command`
    /// keeps running exactly that command, so a launcher script keyed on the
    /// old name still works. A running session carries on under the new name.
    func renameDesk(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let old = desks[i].name
        let a = NSAlert()
        a.messageText = "Rename the \(old) desk"
        a.informativeText = "Letters, numbers, - and _. Saved to ~/.config/coldfall/desks.toml."
        a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.stringValue = old
        a.accessoryView = f
        // Laid out first, or the alert gives the keys to its first button.
        a.layout()
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let new = f.stringValue.trimmingCharacters(in: .whitespaces)
        guard new != old else { return }
        if let why = DeskName.problem(new, existing: desks.map(\.name), current: old) {
            let no = NSAlert(); no.messageText = "Not renamed"; no.informativeText = why; no.runModal()
            return
        }
        guard let i = deskIndex(old) else { return }
        desks[i] = desks[i].renamed(from: old, to: new)
        if let s = sessions.removeValue(forKey: old) {
            s.desk.name = new; sessions[new] = s
            if Holder.rename(from: old, to: new) { s.followRename(to: new) }
        } else { Holder.rename(from: old, to: new) }
        renameDeskState(from: old, to: new)
        ui.save()
        persist()
        sidebar.build(desks: desks)
        installMenu()
        if visible?.desk.name == new {
            sidebar.select(i)
            window.title = "Project Coldfall — \(new)"
            strip.setContext(new)
            meter.currentDesk = new
            updateTermHeader()
        } else if let v = visible, let j = desks.firstIndex(where: { $0.name == v.desk.name }) {
            sidebar.select(j)
        }
    }

    /// Stop a desk's processes to get their memory back. A claude desk holds
    /// close to a gigabyte with its MCP servers, so this is the lever when
    /// many are open. The dialog says what comes back when it starts again,
    /// which depends on who launches it.
    func stopDesk(_ i: Int) {
        guard desks.indices.contains(i), let s = sessions[desks[i].name], s.started else { return }
        let d = desks[i]
        if wraps[d.name] != nil { presentStopWrapping(d, s); return }
        // Whether this desk is known to come back where it was: Coldfall
        // resumes it, or its script says how to start fresh (and so resumes
        // by default). Only then can the dialog promise that.
        let resumes = d.resumesItself || d.fresh != nil
        guard resumes, d.runtime == "claude" else { presentStop(d, s, resumes: resumes, convo: nil); return }
        // Finding the conversation reads transcripts, which on a long-lived
        // folder is seconds of work: not on the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let convo = Reopen.claude(d)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sessions[d.name] === s, s.started else { return }
                self.presentStop(d, s, resumes: resumes, convo: convo)
            }
        }
    }

    /// Stop a desk and start it again: what gets a cut-off desk its home
    /// network back (LocalNetwork). It starts once its holder has gone, so it
    /// can't reattach to the one that is ending.
    func restartDesk(_ i: Int) {
        guard desks.indices.contains(i), let s = sessions[desks[i].name], s.started else { return }
        let d = desks[i]
        let a = NSAlert()
        a.messageText = "Restart \(d.name)?"
        a.informativeText = LocalNetwork.restartBody(after: Resume.afterRestart(d))
        a.addButton(withTitle: "Restart")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn, sessions[d.name] === s else { return }
        restartNow(d, s)
    }

    /// After an update that was asked to: each cut-off desk, one at a time,
    /// once it has been quiet and has nothing running in the background.
    func restartCutOff(jobs: Set<String>, now: Date = Date()) {
        // Desks are still coming back from their holders in the first minute.
        guard var p = ui.restartAfterUpdate, now.timeIntervalSince(launched) > 60 else { return }
        let was = p
        if p.stale(now: now.timeIntervalSince1970) { p.desks = [] }
        // Stopped, or already restarted by hand: nothing left to do.
        p.desks.removeAll { n in sessions[n]?.started != true || !cutOff.contains(n) }
        let next = p.desks.first { n in
            guard let s = sessions[n] else { return false }
            return LocalNetwork.canRestart(cutOff: true, working: lastActivity[n] == .working, blocked: s.isBlocked, draft: s.holdsDraft,
                                           wrapping: wraps[n] != nil || closeAsked[n] != nil, quiet: now.timeIntervalSince(s.lastOutput ?? launched),
                                           sinceKey: now.timeIntervalSince(s.lastKey ?? .distantPast), jobs: jobs.contains(n))
        }
        if let n = next, let s = sessions[n] {
            p.desks.removeAll { $0 == n }
            restartNow(s.desk, s)
        }
        guard p != was else { return }
        ui.restartAfterUpdate = p.desks.isEmpty ? nil : p
        ui.save()
    }

    /// How a desk asked to restart looks (RestartDesk). Helpers nobody has
    /// read yet count as working.
    func restartState(_ n: String, _ s: DeskSession, jobs: Bool, now: Date = Date()) -> RestartDesk.State {
        .init(working: lastActivity[n] == .working, blocked: s.isBlocked, draft: s.holdsDraft, wrapping: wraps[n] != nil || closeAsked[n] != nil, jobs: jobs,
              helpers: s.desk.runtime == "claude" && (helperLists[n]?.contains { $0.working(now: now.timeIntervalSince1970) } ?? true),
              quiet: now.timeIntervalSince(s.lastOutput ?? launched), sinceKey: now.timeIntervalSince(s.lastKey ?? .distantPast))
    }

    /// `coldfall-cli restart`: each desk on the list, one at a time, once it's idle.
    /// `read`: the desks this reading looked for background jobs in.
    func restartAskedDesks(jobs: Set<String>, read: Set<String>, now: Date = Date()) {
        // Desks are still coming back from their holders in the first minute.
        guard var p = ui.restartAsked, now.timeIntervalSince(launched) > 60 else { return }
        let was = p
        p.desks.removeAll { sessions[$0]?.started != true }
        if p.stale(now: now.timeIntervalSince1970) {
            for n in p.desks { _ = Notice.add(desk: n, text: RestartDesk.lateNotice(n)) }
            p.desks = []
        }
        restartWaits = [:]
        var next: String?
        for n in p.desks where read.contains(n) {
            guard let s = sessions[n] else { continue }
            if let why = RestartDesk.waiting(restartState(n, s, jobs: jobs.contains(n), now: now)) { restartWaits[n] = why } else if next == nil { next = n }
        }
        if let n = next, let s = sessions[n] {
            p.desks.removeAll { $0 == n }
            ExitLog.note("restarting the desk \(n), as asked")
            restartNow(s.desk, s)
        }
        guard p != was else { return }
        ui.restartAsked = p.desks.isEmpty ? nil : p
        ui.save()
    }

    func serveRestart(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        var list = ui.restartAsked?.desks ?? []
        let s = sessions[r.desk]
        var a = RestartDesk.decide(r.desk, caller: r.from, desks: desks, running: s?.started == true, asked: list.contains(r.desk), cancel: r.action == "unrestart")
        if a.outcome == .restarting, let s {
            if !list.contains(r.desk) { list.append(r.desk) }
            var st = restartState(r.desk, s, jobs: false); if helperLists[r.desk] == nil { st.helpers = false }
            if let why = RestartDesk.waiting(st) { a.message += " Now \(why)." }
        } else if a.outcome == .cleared { list.removeAll { $0 == r.desk }; restartWaits[r.desk] = nil }
        if a.outcome == .restarting || a.outcome == .cleared {
            ui.restartAsked = list.isEmpty ? nil : .init(desks: list, at: Date().timeIntervalSince1970)
            ui.save()
        }
        RemoteOpen.answer(r, a)
    }

    func restartNow(_ d: Desk, _ s: DeskSession) {
        // Where it is now, to put it back there without taking the keys from
        // a desk you moved on to meanwhile.
        let window = deskWindows[d.name] != nil
        let beside = slots.count > 1 && slotIndex(of: s) != nil
        let hadKeys = visible === s
        let frame = ui.deskWindows[d.name]
        endDesk(d)
        cutOff.remove(d.name)
        var tries = 0
        func startWhenGone() {
            tries += 1
            if Holder.isPresent(desk: d.name) {
                // Still ending after ten seconds: leave it stopped, with its
                // Start button, rather than start one that can't take over.
                guard tries < 40 else { NSSound.beep(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { startWhenGone() }
                return
            }
            guard sessions[d.name] == nil, let k = deskIndex(d.name) else { return }
            if waitingName == d.name { show(k); return }
            openRemotely(d.name, show: false)
            if window {
                if let frame { ui.deskWindows[d.name] = frame }
                popOut(d.name)
            } else if beside, visible != nil, DeskGrid.canAdd(d.name, onScreen: onScreen.map(\.desk.name)) {
                let keys = visible
                openBeside(k)
                if !hadKeys, let keys, let back = slotIndex(of: keys) { focusSlot(back) }
            }
        }
        startWhenGone()
    }
    func applyBudgets(_ r: Usage.Report) {
        lastReport = r
        // A snapshot showing made-up budgets keeps them over the real scan.
        if CommandLine.arguments.contains("--budget-demo") { return }
        var out: [String: DeskBudget.Status] = [:]
        for d in desks where d.budget != nil {
            out[d.name] = DeskBudget.status(spent: DeskBudget.spent(by: d, in: r), budget: d.budget)
        }
        sidebar.budgets = out
    }

    /// A desk's index looked up again by name, for after a dialog: the list
    /// can be regrouped, reordered or shortened under a modal by a reload of
    /// desks.toml, and an index captured before it would then point at the
    /// wrong desk, or off the end.
    func deskIndex(_ name: String) -> Int? { desks.firstIndex { $0.name == name } }

    /// Keep UIState.runningDesks current, so a restart of the Mac or a crash
    /// knows what to offer back. Written only when it changes.
    func noteRunning() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        let now = desks.map(\.name).filter { n in sessions[n].map { $0.started || $0.resolving } ?? false }
        let started = ui.startedSoFar.union(now)
        guard now != ui.runningDesks || ui.startedDesks.map(Set.init) != started else { return }
        ui.runningDesks = now
        ui.startedDesks = started.sorted()
        sidebar.startedDesks = started
        ui.save()
    }

    /// Start every desk on the restore offer, each picking up its
    /// conversation. In the background: the one on screen stays.
    @objc func restoreDesks() {
        let names = restoreOffer
        restoreOffer = []
        for n in names { openRemotely(n, show: false) }
        if let n = waitingName, let i = deskIndex(n) { showWaiting(i) }
    }

    /// Picking a desk. One that's running comes up at once; one that isn't
    /// shows its Start button first, so a stray click starts nothing. Places
    /// that need the desk running (Wrap Up, running a command in it, a new
    /// shell someone just asked for) call show() and start it directly.
    func open(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        if ui.confirmStart, sessions[desks[i].name]?.started != true { showWaiting(i) } else { show(i) }
    }

    /// Put a desk on screen without starting it: the rail, the title, the
    /// file tree all follow it, and a Start button (Return) starts it. So
    /// launching the app starts nothing.
    func showWaiting(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        if let w = deskWindows[d.name] { w.front(); return }
        if sessions[d.name]?.started == true { show(i); return }
        visible?.container.removeFromSuperview()
        visible?.isVisible = false
        visible = nil
        slots[keySlot].session = nil
        stoppedNote?.removeFromSuperview(); stoppedNote = nil

        let title = NSTextField(labelWithString: "\(d.name)")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = Theme.ui.text
        let start = NSButton(title: "Start \(d.name)", target: self, action: #selector(startWaiting))
        start.bezelStyle = .rounded
        start.keyEquivalent = "\r"
        let hint = NSTextField(labelWithString: "Nothing runs until you press Start, or Return.")
        hint.textColor = Theme.ui.dimText
        var views: [NSView] = [title, start, hint]
        // What was running before a restart of the Mac, offered back.
        if let line = RestoreOffer.line(restoreOffer) {
            let note = NSTextField(wrappingLabelWithString: line)
            note.textColor = Theme.ui.dimText
            note.alignment = .center
            note.preferredMaxLayoutWidth = 420
            let again = NSButton(title: RestoreOffer.button(restoreOffer), target: self, action: #selector(restoreDesks))
            again.bezelStyle = .rounded
            let gap = NSView(); gap.heightAnchor.constraint(equalToConstant: 8).isActive = true
            views += [gap, note, again]
        }
        // Over its budget: say so before it starts spending more.
        if let r = lastReport,
           case .over = DeskBudget.status(spent: DeskBudget.spent(by: d, in: r), budget: d.budget),
           let line = DeskBudget.label(DeskBudget.status(spent: DeskBudget.spent(by: d, in: r), budget: d.budget)) {
            let over = NSTextField(labelWithString: "Over budget: " + line + ".")
            over.textColor = .systemRed
            views.insert(over, at: 1)
        }
        let box = NSStackView(views: views)
        box.orientation = .vertical; box.alignment = .centerX; box.spacing = 12
        box.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(box)
        NSLayoutConstraint.activate([
            box.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            box.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
        stoppedNote = box
        waitingName = d.name

        sidebar.select(i)
        window.title = "Project Coldfall — \(d.name)"
        strip.setContext(d.name)
        meter.currentDesk = d.name
        watcher.start(root: d.resolvedCwd)
        tree.setRoot(d.resolvedCwd)
    }

    @objc func startWaiting() {
        guard let n = waitingName, let i = deskIndex(n) else { return }
        show(i)
    }

    /// A folder ⌘-clicked in a desk's terminal: the desk already working
    /// there, or a new shell desk named after the folder, started.
    func openShell(in folder: String) {
        if let n = FileLink.desk(for: folder, in: desks), let i = deskIndex(n) { show(i); return }
        let d = DeskConfig.newShellDesk(in: desks, cwd: folder, named: (folder as NSString).lastPathComponent)
        desks.append(d)
        guard persist() else { return }
        desks = DeskOrder.grouped(desks)
        refreshRail()
        installMenu()
        if let i = deskIndex(d.name) { show(i) }
    }

    /// A new plain shell as its own desk, in the folder of the desk on screen.
    @objc func newShellDesk() {
        let cwd = visible?.desk.cwd ?? waitingName.flatMap { n in desks.first { $0.name == n }?.cwd }
        let d = DeskConfig.newShellDesk(in: desks, cwd: cwd)
        desks.append(d)
        guard persist() else { return }
        desks = DeskOrder.grouped(desks)
        refreshRail()
        installMenu()
        if let i = desks.firstIndex(where: { $0.name == d.name }) { show(i) }
    }

    /// End a desk's session, already confirmed.
    /// What the controller keeps per desk, carried over to a new name.
    func renameDeskState(from old: String, to new: String) {
        func move<V>(_ m: inout [String: V]) { if let v = m.removeValue(forKey: old) { m[new] = v } }
        move(&inventoryNews); move(&lastVisited); move(&memory)
        move(&lastActivity); move(&lastTold); move(&lastAlerted); move(&phoneAlerted); move(&noticePhoned)
        move(&prBannered); move(&ui.prDismissed)
        move(&wrapNotes); move(&ui.wrapNoted); move(&ui.summarised); move(&ui.wrappedUp); move(&ui.wrapNext); move(&wraps); move(&lastAnswer); move(&chatSources)
        if cutOff.remove(old) != nil { cutOff.insert(new) }
        helperLists.removeValue(forKey: old); helperReaders.removeValue(forKey: old)
        helpersWindows[old]?.close()        // it is titled and fed by the old name
        renameDeskWindow(from: old, to: new)
        prAlerts.removeAll { $0.desk == old }
        movedOnPaths.removeValue(forKey: old)
        Notice.clear(desk: old)
        Decision.rename(from: old, to: new)
        if let i = ui.restartAsked?.desks.firstIndex(of: old) { ui.restartAsked?.desks[i] = new }
        KeptRules.rename(from: old, to: new)
        ui.tabLayout.renamed(from: old, to: new)
    }

    /// And forgotten, for a desk that is gone.
    func forgetDeskState(_ name: String) {
        inventoryNews.removeValue(forKey: name); lastVisited.removeValue(forKey: name)
        memory.removeValue(forKey: name); lastActivity.removeValue(forKey: name); lastTold.removeValue(forKey: name)
        lastAlerted.removeValue(forKey: name); phoneAlerted.removeValue(forKey: name)
        noticePhoned.removeValue(forKey: name)
        movedOnPaths.removeValue(forKey: name)
        Notice.clear(desk: name)
        Decision.clear(desk: name, all: true)
        prBannered.removeValue(forKey: name); ui.prDismissed.removeValue(forKey: name)
        wrapNotes.removeValue(forKey: name); ui.wrapNoted.removeValue(forKey: name); ui.summarised.removeValue(forKey: name); ui.wrappedUp.removeValue(forKey: name)
        ui.wrapNext.removeValue(forKey: name); wraps.removeValue(forKey: name)
        lastAnswer.removeValue(forKey: name); chatSources.removeValue(forKey: name); cutOff.remove(name)
        helperLists.removeValue(forKey: name); helperReaders.removeValue(forKey: name)
        helpersWindows[name]?.close()
        prAlerts.removeAll { $0.desk == name }
    }

    func endDesk(_ d: Desk) {
        guard let s = sessions[d.name] else { return }
        closeDeskWindow(d.name)
        // Out of the table first, so the exit callbacks find nothing to tidy.
        sessions.removeValue(forKey: d.name)
        memory.removeValue(forKey: d.name)
        closedDesks.closed(d.name)
        clearStayedOpen(d.name)
        s.terminateAll()
        // One of several on screen: its place closes and the rest stay.
        if slots.count > 1, let k = slotIndex(of: s) {
            closeSlot(k)
        } else if visible === s {
            s.container.removeFromSuperview()
            visible = nil
            slots[keySlot].session = nil
            // Stopped, it waits on its Start button like any desk not running.
            if let i = desks.firstIndex(where: { $0.name == d.name }) { showWaiting(i) }
        }
    }
}
