// What coldfall-cli and other desks ask for.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// Answer `coldfall-cli open` and keep status.json fresh (see RemoteOpen).
    /// Called from the activity tick; does its own pacing.
    func serveRemote(_ map: [String: DeskStatus]) {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        let now = Date()
        var changed = false
        if now.timeIntervalSince(lastRemoteServe) >= 1 {
            lastRemoteServe = now
            checkCloses(now: now)
            for r in RemoteOpen.pending(now: now) {
                switch RemoteOpen.route(r) {
                case .readOrSend: serveReadSend(r); continue
                case .sleep: serveSleep(r); continue
                case .close: serveClose(r); changed = true; continue
                case .notify: serveNotify(r); continue
                case .decide: serveDecide(r); continue
                case .update: serveUpdate(r); continue
                case .restart: serveRestart(r); changed = true; continue
                case .show: serveShow(r); continue
                case .unknown:
                    // From a newer coldfall-cli: never taken for "open".
                    if RemoteOpen.claim(r) { RemoteOpen.answer(r, RemoteOpen.Answer(.empty, "This Coldfall doesn't know how to \(r.action ?? ""). Update it first.")) }
                    continue
                case .open: break
                }
                guard RemoteOpen.claim(r) else { continue }
                let running = Set(sessions.filter { $0.value.started || $0.value.resolving || $0.value.holding }.keys)
                let a = RemoteOpen.decide(r.desk, names: desks.map(\.name),
                                          hidden: Set(desks.filter(\.hidden).map(\.name)), running: running)
                if a.outcome == .started { openRemotely(r.desk, show: r.show); changed = true }
                else if a.outcome == .alreadyRunning, r.show, let i = deskIndex(r.desk) { show(i) }
                RemoteOpen.answer(r, a)
            }
        }
        // Every second: `coldfall-cli wait` is watching it.
        if changed || now.timeIntervalSince(lastRemoteStatus) >= 1 {
            lastRemoteStatus = now
            RemoteOpen.writeStatus(RemoteOpen.Status(desks: desks.map { d in
                let s = sessions[d.name]
                let act: String
                switch map[d.name]?.activity {
                case .working?: act = "working"
                case .ready?: act = "ready"
                case .blocked?: act = "blocked"
                default: act = "quiet"
                }
                return RemoteOpen.DeskState(name: d.name, running: s.map { $0.started || $0.resolving } ?? false, activity: act,
                                            turnEndedAt: s?.turnEndedAt?.timeIntervalSince1970,
                                            needsYou: s?.isBlocked, outputAt: s?.lastOutput?.timeIntervalSince1970,
                                            signaled: s?.isSignaled, wrapping: wraps[d.name] != nil || closeAsked[d.name] != nil,
                                            restarting: ui.restartAsked?.desks.contains(d.name) == true ? restartWaits[d.name] ?? "it has to be quiet for two minutes" : "")
            }, version: SelfUpdate.version))
        }
    }

    /// `coldfall-cli update` (see UpdateAsk).
    func serveUpdate(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        let check = r.text?.contains("check") == true
        let a = UpdateAsk.decide(caller: r.from, desks: desks, check: check, updateState())
        if a.outcome == .updating, let root = SelfUpdate.sourceRoot {
            ExitLog.note("update asked for by \(r.from ?? "coldfall-cli")")
            SelfUpdate.unattended(root: root, pull: r.text?.contains("no-pull") != true) { [weak self] in
                self.map { UpdateAsk.problem($0.updateState()) } ?? "Coldfall is closing"
            }
        }
        RemoteOpen.answer(r, a)
    }

    /// `coldfall-cli show`: Coldfall isn't brought forward.
    func serveShow(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        let path = r.text ?? ""
        if let why = ShowFile.problem(path) { RemoteOpen.answer(r, .init(.empty, why)); return }
        showQuietly([URL(fileURLWithPath: path)])
        RemoteOpen.answer(r, .init(.shown, "Showing \((path as NSString).lastPathComponent) in Coldfall's reader."))
    }

    func updateState() -> UpdateAsk.State {
        .init(source: SelfUpdate.sourceRoot != nil, ends: SelfUpdate.runningDesks(), unsaved: reader.hasUnsavedEdits,
              dialog: NSApp.modalWindow != nil, updating: SelfUpdate.busy)
    }

    /// `coldfall-cli notify`: a desk asking for you in its own words (see
    /// Notice). A banner on the Mac now; a phone hears of it once you've
    /// walked away (the activity tick, as for a desk's own question).
    func serveNotify(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        let a = RemoteOpen.notify(r, names: desks.map(\.name), hidden: Set(desks.filter(\.hidden).map(\.name)))
        if a.outcome == .noticed, ui.notifyDesks, let n = Notice.all().first(where: { $0.desk == r.desk }) {
            notifier.notice(id: "notice." + r.desk, title: "\(r.desk) needs you", body: n.text)
        }
        if a.outcome == .cleared { notifier.clearNotice(desk: r.desk) }
        RemoteOpen.answer(r, a)
    }

    /// `coldfall-cli read` and `send`. A send held back by a half-typed
    /// message stays on the queue and is looked at again each second.
    func serveReadSend(_ r: RemoteOpen.Request) {
        let names = desks.map(\.name), hidden = Set(desks.filter(\.hidden).map(\.name))
        let s = sessions[r.desk]
        if r.action == "read" {
            // Reading needs no agent, so no process-table check.
            let target = s.map { RemoteOpen.Target(running: $0.started, agent: true) }
            guard RemoteOpen.claim(r) else { return }
            if let no = RemoteOpen.refuseRead(r.desk, names: names, hidden: hidden, target: target) { RemoteOpen.answer(r, no); return }
            var a = RemoteOpen.Answer(.read, "")
            a.text = s?.screenText(lines: r.lines ?? 60)
            RemoteOpen.answer(r, a)
            return
        }
        let text = r.text ?? ""
        // From another desk, to a desk under review: it waits in Needs You,
        // whether or not the desk is running now (RelayReview).
        if RelayReview.holds(to: r.desk, from: r.from, reviewed: ui.reviewMessages), let from = r.from,
           names.contains(r.desk), !hidden.contains(r.desk) {
            guard RemoteOpen.claim(r) else { return }
            holdRelay(RelayReview.Held(from: from, to: r.desk, text: text))
            RemoteOpen.answer(r, RemoteOpen.Answer(.held, RelayReview.heldMessage(to: r.desk)))
            return
        }
        // A half-typed message holds the send without taking it, so the
        // caller can still withdraw it cleanly.
        if s?.holdsDraft == true, s?.isBlocked == false, s?.started == true { return }
        guard RemoteOpen.claim(r) else { return }
        if let no = RemoteOpen.refuseSend(r.desk, names: names, hidden: hidden, target: s?.remoteTarget(), text: text) {
            RemoteOpen.answer(r, no.outcome == .draft ? RemoteOpen.Answer(.draft, "Someone started typing into \(r.desk) just now; nothing was sent.") : no)
            return
        }
        var a = RemoteOpen.Answer(.sent, "Sent to \(r.desk).")
        a.text = s?.screenText(lines: 400)
        a.at = Date().timeIntervalSince1970
        s?.typeOnBehalf(RemoteOpen.keystrokes(text))
        RemoteOpen.answer(r, a)
    }

    // MARK: - messages from other desks, held for review (RelayReview)

    func holdRelay(_ h: RelayReview.Held) {
        ui.heldRelays = RelayReview.adding(h, to: ui.heldRelays)
        ui.save()
        if ui.notifyDesks {
            notifier.notice(id: "relay." + h.id, title: "\(h.from) has a message for \(h.to)",
                            body: "Waiting in Needs You for you to approve: " + String(h.text.prefix(160)))
        }
        feed.refresh(force: true)
    }

    func relayCards() -> [FeedPanel.Item] {
        ui.heldRelays.compactMap { h in
            guard let d = desks.first(where: { $0.name == h.to }), !d.hidden else { return nil }
            return FeedPanel.Item(desk: h.to, runtime: d.runtime, icon: d.icon, reason: "has a message from \(h.from) to review",
                                  prompt: nil, tail: h.text, unread: "", relay: h.id)
        }
    }

    /// Approve, edit or drop a held message. A line for the card when it
    /// couldn't be sent; nil when it's dealt with.
    func relayChoice(_ id: String, _ c: FeedPanel.RelayChoice) -> String? {
        guard let i = ui.heldRelays.firstIndex(where: { $0.id == id }) else { return nil }
        var h = ui.heldRelays[i]
        switch c {
        case .drop:
            ui.heldRelays.remove(at: i); ui.save()
            return nil
        case .edit:
            let a = NSAlert()
            a.messageText = "Edit the message from \(h.from) to \(h.to)"
            a.informativeText = "It's typed into \(h.to) as you leave it here."
            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 140))
            tv.string = h.text
            tv.isRichText = false
            tv.font = .systemFont(ofSize: 13)
            let sc = NSScrollView(frame: tv.frame)
            sc.hasVerticalScroller = true
            sc.documentView = tv
            a.accessoryView = sc
            a.addButton(withTitle: "Send")
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
            let t = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return "Nothing to send: the message is empty." }
            h.text = t
        case .approve:
            break
        }
        guard let k = ui.heldRelays.firstIndex(where: { $0.id == id }) else { return nil }
        // Not running (a wake held before it started): start it, and type
        // the message once the agent is up.
        guard sessions[h.to]?.started == true else {
            ui.heldRelays.remove(at: k); ui.save()
            openRemotely(h.to, show: false)
            sendWhenReady(h, tries: 45)
            return nil
        }
        if let no = relaySendRefusal(h) { return no }
        sessions[h.to]?.typeOnBehalf(RemoteOpen.keystrokes(h.text))
        ui.heldRelays.remove(at: k); ui.save()
        return nil
    }

    /// Why a held message can't be typed into its desk now, or nil.
    func relaySendRefusal(_ h: RelayReview.Held) -> String? {
        let s = sessions[h.to]
        if s?.holdsDraft == true { return "Not sent: someone is typing in \(h.to). Try again in a moment." }
        if let no = RemoteOpen.refuseSend(h.to, names: desks.map(\.name), hidden: Set(desks.filter(\.hidden).map(\.name)),
                                          target: s?.remoteTarget(), text: h.text) {
            return "Not sent: " + no.message
        }
        return nil
    }

    /// A desk just started for an approved message: type it once the agent
    /// is up (running, and its screen quiet for 3 seconds). Given up on, the
    /// message goes back to Needs You rather than being lost.
    func sendWhenReady(_ h: RelayReview.Held, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            let s = self.sessions[h.to]
            let quiet = s?.lastOutput.map { Date().timeIntervalSince($0) >= 3 } ?? false
            if s?.started == true, quiet, self.relaySendRefusal(h) == nil {
                s?.typeOnBehalf(RemoteOpen.keystrokes(h.text))
                return
            }
            if tries > 0 { self.sendWhenReady(h, tries: tries - 1); return }
            self.ui.heldRelays = RelayReview.adding(h, to: self.ui.heldRelays); self.ui.save()
            self.feed.refresh(force: true)
        }
    }

    /// `coldfall-cli wake` putting a desk it woke back to sleep: as Sleep
    /// does after idle time, unless someone has started using it since.
    func serveSleep(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        guard let s = sessions[r.desk], let d = desks.first(where: { $0.name == r.desk }) else {
            RemoteOpen.answer(r, RemoteOpen.Answer(.keptAwake, "\(r.desk) isn't running any more.")); return
        }
        let since = r.since.map { Date(timeIntervalSince1970: $0) } ?? .distantFuture
        if let why = Wake.keepAwake(wasRunning: false, running: s.started, blocked: s.isBlocked,
                                    onScreen: slotIndex(of: s) != nil || deskWindows[d.name] != nil || (peek.isOpen && peek.desk == d.name),
                                    draft: s.holdsDraft, typedSince: (s.lastKey ?? .distantPast) > since) {
            RemoteOpen.answer(r, RemoteOpen.Answer(.keptAwake, "Left \(d.name) running: \(why).")); return
        }
        // A desk that picks up its conversation rests with the moon on its
        // row; one with its own command is simply stopped.
        if d.resumesItself, !ui.sleeping.contains(d.name) { ui.sleeping.append(d.name); ui.save() }
        sessions.removeValue(forKey: d.name)
        memory.removeValue(forKey: d.name)
        s.terminateAll()
        RemoteOpen.answer(r, RemoteOpen.Answer(.slept, d.resumesItself ? "Put \(d.name) back to sleep." : "Stopped \(d.name)."))
    }

    /// Start a desk for someone who isn't at the Mac. Like a click, but it
    /// never asks the start-fresh question (nobody is there to answer it, so
    /// it picks up where it left off), and unless asked it leaves the screen
    /// on whatever desk is showing.
    func openRemotely(_ name: String, show onScreen: Bool) {
        guard let i = deskIndex(name) else { return }
        let d = desks[i]
        let s = sessions[d.name] ?? {
            let new = DeskSession(desk: d)
            new.processDelegate = self
            sessions[d.name] = new
            return new
        }()
        // The size it will have on screen, so the agent draws for it now
        // rather than for a zero-size terminal.
        s.container.translatesAutoresizingMaskIntoConstraints = true
        s.container.frame = host.bounds
        s.container.layoutSubtreeIfNeeded()
        checkInventory(d)
        s.startIfNeeded()
        // Started first, so show() finds it on its way and asks nothing.
        if onScreen { show(i) }
        refreshRail()
    }
}
