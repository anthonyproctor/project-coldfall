// Wrap Up & Stop, and closing a desk by asking.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// The Stop question, on its own so a snapshot can draw it.
    func stopAlert(_ d: Desk, resumes: Bool, convo: ConversationInfo?) -> (alert: NSAlert, wrap: Bool) {
        let a = NSAlert()
        a.messageText = "Stop \(d.name)?"
        if resumes {
            a.informativeText = Reopen.stopBody(desk: d, memory: memory[d.name], convo)
        } else {
            var info = "Ends its processes"
            if let m = memory[d.name] { info += " and frees about \(m)" }
            info += ". Click the desk to start it again."
            if let after = Resume.afterRestart(d) { info += "\n\n" + after }
            a.informativeText = info
        }
        a.addButton(withTitle: "Stop")                       // the default
        let wrap = resumes && Reopen.offersWrapUp(desk: d, convo)
        if wrap { a.addButton(withTitle: "Wrap Up & Stop") }
        a.addButton(withTitle: "Cancel")
        return (a, wrap)
    }

    func presentStop(_ d: Desk, _ s: DeskSession, resumes: Bool, convo: ConversationInfo?) {
        let q = stopAlert(d, resumes: resumes, convo: convo)
        let r = q.alert.runModal()
        // Ended some other way while the question was up.
        guard sessions[d.name] === s else { return }
        if r == .alertFirstButtonReturn { endDesk(d); return }
        if q.wrap, r == .alertSecondButtonReturn { wrapUp(d, s) }
    }

    /// Stop, on a desk already wrapping up.
    func presentStopWrapping(_ d: Desk, _ s: DeskSession) {
        let q = WrapUp.stopping(desk: d.name)
        let a = NSAlert()
        a.messageText = q.title
        a.informativeText = q.body
        a.addButton(withTitle: "Let It Finish")
        a.addButton(withTitle: "Stop Now")
        a.addButton(withTitle: "Keep It Running")
        let r = a.runModal()
        guard sessions[d.name] === s else { return }
        if r == .alertSecondButtonReturn { endDesk(d) }
        if r == .alertThirdButtonReturn { wraps[d.name] = nil }
    }

    /// Ask the desk to save what matters, and stop it once it says it has.
    /// You stay where you are; its row says how it's going.
    func wrapUp(_ d: Desk, _ s: DeskSession) {
        guard wraps[d.name] == nil else { return }
        guard !s.agentGone else {
            let a = NSAlert()
            a.messageText = "\(d.name)'s agent has already exited"
            a.informativeText = "Only a shell pane is left, so there is nothing to wrap up. Stop the desk and start it again."
            a.runModal(); return
        }
        // The same rules as a send: never into a question (Enter would answer
        // it), never over a message you're writing, never into a bare shell.
        let t = s.remoteTarget()
        if !t.agent || t.blocked {
            let a = NSAlert()
            a.messageText = t.agent ? "\(d.name) is waiting on a question" : "\(d.name)'s agent isn't running"
            a.informativeText = t.agent ? "Answer it first, then Wrap Up & Stop." : "Only a shell is left, so there's nothing to wrap up. Stop the desk instead."
            a.runModal(); return
        }
        if t.draft {
            // The keys say so, and they can be wrong: you can see the box.
            let q = WrapUp.halfTyped(desk: d.name)
            let a = NSAlert()
            a.messageText = q.title
            a.informativeText = q.body
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Wrap Up Anyway")
            guard a.runModal() == .alertSecondButtonReturn, sessions[d.name] === s else { return }
            let again = s.remoteTarget()
            guard again.agent, !again.blocked else { NSSound.beep(); return }
        }
        askToWrapUp(d, s)
    }

    /// The asking itself, once it's known that the desk can take it.
    func askToWrapUp(_ d: Desk, _ s: DeskSession) {
        closeAsked[d.name] = nil
        let code = WrapUp.code()
        if s.onTurnStart == nil { s.onTurnStart = { [weak self, weak s] in if let s { self?.turnStarted(s) } } }
        s.typeOnBehalf(RemoteOpen.keystrokes(WrapUp.prompt(code: code)))
        // Why it stayed open last time is old news now.
        clearStayedOpen(d.name)
        // After the typing, which starts a turn of its own.
        wraps[d.name] = Wrapping(session: s, code: code, sent: Date())
        guard wrapTimer == nil else { return }
        wrapTimer = Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkWraps() }
    }

    /// Take down "stayed open", when it is wrapped up again or stopped. A
    /// reminder the desk left stays: stopping it doesn't make that done.
    func clearStayedOpen(_ name: String) {
        guard Notice.all().contains(where: { $0.desk == name && $0.text.hasPrefix(WrapUp.stayed(name)) }) else { return }
        Notice.clear(desk: name); notifier.clearNotice(desk: name)
    }

    /// Something was sent to a desk: yours, or another desk's.
    func turnStarted(_ s: DeskSession) {
        // A terminal may report the request's own typing a moment late.
        // You sent it something after it was asked to close: it stays.
        for (name, c) in closeAsked where c.session === s { closeAsked[name] = nil }
        if let w = wraps.first(where: { $0.value.session === s }), Date().timeIntervalSince(w.value.sent) > 1 { wraps[w.key]?.carriedOn = true }
        snapshotTurn(s)
    }

    func checkWraps() {
        for (name, w) in wraps where sessions[name] !== w.session { wraps[name] = nil }     // stopped some other way
        guard !wraps.isEmpty else { wrapTimer?.invalidate(); wrapTimer = nil; wrapTail.keep([]); return }
        let now = Date()
        for (name, w) in wraps {
            let s = w.session
            let step = WrapUp.step(WrapUp.Facts(
                reply: w.reply, replyFor: now.timeIntervalSince(w.replyAt),
                quiet: now.timeIntervalSince(max(s.lastOutput ?? w.sent, w.sent)),
                turnOver: s.isSignaled ? (s.turnEndedAt ?? .distantPast) > w.sent : nil,
                blocked: s.isBlocked, draft: s.holdsDraft, carriedOn: w.carriedOn, agentGone: s.agentGone,
                elapsed: now.timeIntervalSince(w.sent)))
            switch step {
            case .wait: break
            case .stop(let next):
                wraps[name] = nil
                wrapNotes[name] = nil
                ui.wrappedUp[name] = now.timeIntervalSince1970
                ui.wrapNext[name] = next.isEmpty ? nil : next
                ui.save()
                let away = !NSApp.isActive
                endDesk(s.desk)
                if away, ui.notifyDesks {
                    notifier.notice(id: "wrapped." + name, title: "\(name) wrapped up and stopped", body: next.isEmpty ? "Its notes are saved." : "Next: \(next)")
                }
            case .stay(var why):
                wraps[name] = nil
                // An agent that exits leaves a shell in its pane, not a closed one.
                if why == .unconfirmed, !s.agentAlive() { why = .agentGone }
                guard let text = WrapUp.notice(desk: name, why), let n = Notice.add(desk: name, text: text) else { break }
                if ui.notifyDesks { notifier.notice(id: "notice." + name, title: "\(name) stayed open", body: n.text) }
            }
        }
        readWraps()
    }

    /// Each wrapping desk's last word, from what its conversation gained.
    func readWraps() {
        guard !wrapReading, !wraps.isEmpty else { return }
        wrapReading = true
        let ask = wraps.map { (name: $0.key, desk: $0.value.session.desk, code: $0.value.code) }
        let tail = wrapTail
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let live = Helpers.sessions()
            var said: [(name: String, code: String, reply: WrapUp.Reply?)] = []
            for q in ask {
                guard let l = live[Reopen.title(of: q.desk)],
                      let v = tail.read(Helpers.transcript(session: l.id, cwd: l.cwd), vendor: "claude") else { continue }
                said.append((q.name, q.code, WrapUp.reply(in: v.messages, code: q.code)))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.wrapReading = false
                for r in said where self.wraps[r.name]?.code == r.code && self.wraps[r.name]?.reply != r.reply {
                    self.wraps[r.name]?.reply = r.reply
                    self.wraps[r.name]?.replyAt = Date()
                }
            }
        }
    }

    /// `coldfall-cli close` (CloseDesk).
    func serveClose(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        guard let d = desks.first(where: { $0.name == r.desk }) else {
            RemoteOpen.answer(r, RemoteOpen.Answer(.unknownDesk, "There's no desk called \"\(r.desk)\".")); return
        }
        let s = sessions[d.name], t = s?.remoteTarget()
        let a = CloseDesk.decide(d, caller: r.from, CloseDesk.State(
            running: s?.started == true, agent: t?.agent == true && s?.agentGone != true, blocked: s?.isBlocked == true,
            draft: s?.holdsDraft == true, working: lastActivity[d.name] == .working, wrapping: wraps[d.name] != nil,
            wraps: d.runtime == "claude" && d.host == nil && d.freshCommand() != nil))
        if a.outcome == .closing, let s, wraps[d.name] == nil {
            if CloseDesk.isSelf(r.from, d) {
                if s.onTurnStart == nil { s.onTurnStart = { [weak self, weak s] in if let s { self?.turnStarted(s) } } }
                closeAsked[d.name] = (s, Date())
            } else { askToWrapUp(d, s) }
        }
        RemoteOpen.answer(r, a)
    }

    /// Every second or so: a desk that asked to close itself is asked to
    /// wrap up once its reply has ended.
    func checkCloses(now: Date = Date()) {
        for (name, c) in closeAsked {
            let s = c.session
            guard sessions[name] === s, s.started else { closeAsked[name] = nil; continue }
            switch CloseDesk.step(elapsed: now.timeIntervalSince(c.at), turnOver: s.isSignaled ? (s.turnEndedAt ?? .distantPast) > c.at : nil,
                                  quiet: now.timeIntervalSince(max(s.lastOutput ?? c.at, c.at)), blocked: s.isBlocked, draft: s.holdsDraft, agentGone: s.agentGone) {
            case .wait: break
            case .drop: closeAsked[name] = nil
            case .wrapUp: askToWrapUp(s.desk, s)
            case .late:
                closeAsked[name] = nil
                if let n = Notice.add(desk: name, text: CloseDesk.lateNotice(name)), ui.notifyDesks { notifier.notice(id: "notice." + name, title: "\(name) stayed open", body: n.text) }
            }
        }
    }

    /// What comes next, typed into a fresh conversation once it is up, for
    /// the person to send. Not if they have started on something themselves.
    func typeNext(_ s: DeskSession, _ next: String, tries: Int = 20) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak s] in
            guard let self, let s, self.sessions[s.desk.name] === s, !s.holdsDraft, !s.isWorkingOnAsked else { return }
            let quiet = s.lastOutput.map { Date().timeIntervalSince($0) >= 3 } ?? false
            if s.started, quiet, !s.isBlocked, s.agentAlive() {
                s.typeOnBehalf(Array(RemoteOpen.typable(WrapUp.pickUp(next: next)).utf8))
            } else if tries > 0 { self.typeNext(s, next, tries: tries - 1) }
        }
    }
}
