// Schedules, past conversations, forks and hand offs.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    @objc func openSchedules() {
        if schedules.isOpen { schedules.close(); return }
        schedules.deskNames = { [weak self] in self?.desks.map(\.name) ?? [] }
        schedules.onRunNow = { [weak self] sc in self?.perform(sc, due: Date()) }
        schedules.open(over: window)
    }

    /// Every half minute: run what is due, note what was missed.
    func runSchedules() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        let now = Date(), names = desks.map(\.name)
        for sc in Schedule.load() where sc.problem(desks: names) == nil {
            switch sc.due(now: now, handled: scheduleHandled[sc.name], since: schedulesSince) {
            case .no: break
            case .missed(let at):
                scheduleHandled[sc.name] = at
                Schedule.record(Schedule.Run(name: sc.name, at: at.timeIntervalSince1970, outcome: .missed))
            case .run(let at):
                // Marked first, so a slow precheck can't run it twice.
                scheduleHandled[sc.name] = at
                perform(sc, due: at)
            }
        }
    }

    /// One run: the precheck, your quota line, then the send every send goes through.
    func perform(_ sc: Schedule, due: Date) {
        guard let d = desks.first(where: { $0.name == sc.desk }) else { return }
        let folder = d.resolvedCwd
        DispatchQueue.global(qos: .utility).async {
            let ok = Schedule.precheckPasses(sc.precheck, folder: folder)
            let limits = Limits.all()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                func done(_ o: Schedule.Outcome, _ note: String? = nil) {
                    Schedule.record(Schedule.Run(name: sc.name, at: due.timeIntervalSince1970, outcome: o, note: note))
                    if self.schedules.isOpen { self.schedules.reload() }
                }
                guard ok else { return done(.skippedPrecheck) }
                if let line = sc.skipOverWeekPct,
                   let used = limits.first(where: { $0.vendor == d.vendorLabel || $0.vendor == d.runtime })?.liveWeekPct, used >= line {
                    return done(.skippedQuota, "\(d.vendorLabel) is at \(Int(used))% of its week")
                }
                let a = self.inboxSend(sc.desk, text: sc.prompt)
                switch a.outcome {
                case .sent: done(.sent)
                case .notRunning, .blocked, .draft, .hiddenDesk: done(.skippedBusy, a.message)
                default: done(.failed, a.message)
                }
            }
        }
    }
    /// Every conversation in this desk's folder, to search and resume.
    @objc func openConversations() {
        if transcripts.isOpen { transcripts.close(); return }
        guard let name = waitingName ?? activeSession?.desk.name, let d = desks.first(where: { $0.name == name }) else { NSSound.beep(); return }
        transcripts.onOpen = { [weak self] cmd in
            // Beside the desk, in a shell: the desk's own agent carries on.
            guard let self, let i = self.deskIndex(d.name) else { return }
            if self.sessions[d.name]?.started != true { self.show(i) }
            guard let s = self.sessions[d.name] else { return }
            if !s.splitRunning(cmd) { NSSound.beep(); return }
            self.updateTermHeader()
            self.window.makeFirstResponder(s.focusedPane.terminal.view)
        }
        transcripts.open(over: window, desk: d.name, folder: d.resolvedCwd)
    }

    // MARK: - fork, and hand off

    /// The desk's conversation, forked by its vendor's own command in a
    /// shell split beside it. The original carries on untouched.
    @objc func forkConversation() {
        guard let s = activeSession, s.started, !s.agentGone else { NSSound.beep(); return }
        let d = s.desk
        let folder = d.resolvedCwd
        let acct = d.claudeAccount()
        DispatchQueue.global(qos: .userInitiated).async {
            // Finding the session reads transcripts: not on the main thread.
            let id = d.runtime == "claude"
                ? Resume.claudeSession(named: d.conversation ?? d.name, cwd: folder, root: acct?.projectsRoot() ?? Resume.claudeProjectsRoot)
                : nil
            let cmd = Handoff.forkCommand(runtime: d.runtime, claudeSession: id, account: acct?.path())
            DispatchQueue.main.async { [weak self, weak s] in
                guard let self, let s else { return }
                guard let cmd else {
                    let a = NSAlert()
                    a.messageText = "This desk's conversation can't be forked from here"
                    a.informativeText = d.runtime == "claude"
                        ? "Coldfall couldn't find the conversation's id. It can once the desk has been named by Coldfall and has said something."
                        : "\(AgentOffer.shortName(d.runtime)) has no fork command Coldfall knows. Claude Code and Codex do."
                    a.runModal()
                    return
                }
                if !s.splitRunning(cmd) { NSSound.beep(); return }
                self.updateTermHeader()
                self.window.makeFirstResponder(s.focusedPane.terminal.view)
            }
        }
    }

    /// The end of this desk's screen, handed to another running desk as
    /// history. Asks first, saying how much goes and that nothing is redacted.
    @objc func handOff() {
        guard let s = activeSession, s.started else { NSSound.beep(); return }
        let from = s.desk
        let others = desks.filter { d in
            d.name != from.name && !d.hidden && d.runtime != "shell" && sessions[d.name]?.started == true
        }
        guard !others.isEmpty else {
            let a = NSAlert()
            a.messageText = "No other desk is running"
            a.informativeText = "Start the desk you want to hand this work to, then try again."
            a.runModal()
            return
        }
        let history = Handoff.tail(s.screenText(lines: 4000))
        let pick = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26), pullsDown: false)
        for d in others {
            pick.addItem(withTitle: "\(d.name)  ·  \(d.claudeAccount()?.vendor ?? AgentOffer.shortName(d.runtime))")
            pick.lastItem?.representedObject = d.name
            pick.lastItem?.image = VendorIcon.image(runtime: d.runtime, icon: d.icon, size: 14)
        }
        let a = NSAlert()
        a.messageText = "Hand \(from.name)'s work to another desk?"
        a.informativeText = Handoff.warning(to: "the desk you choose", history: history)
            + " The other agent is told it is history to read, to check the folder first, and to change nothing yet."
        a.accessoryView = pick
        a.addButton(withTitle: "Hand Off"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn, let to = pick.selectedItem?.representedObject as? String else { return }
        let msg = Handoff.compose(from: from.name, vendor: from.claudeAccount()?.vendor ?? AgentOffer.shortName(from.runtime),
                                  folder: (from.resolvedCwd as NSString).abbreviatingWithTildeInPath, history: history)
        let r = inboxSend(to, text: msg)
        if r.outcome == .sent { showDesk(named: to) }
        else {
            let b = NSAlert()
            b.messageText = "Nothing was handed off"
            b.informativeText = r.message
            b.runModal()
        }
    }
}
