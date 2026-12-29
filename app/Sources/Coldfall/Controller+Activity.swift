// The once-a-second look at every desk, Activity and Changes.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    func watchMovedOn() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        movedOnTimer = Timer.inEveryMode(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, !self.movedOnBusy else { return }
            var asking: [(name: String, desk: Desk, at: Date, path: String?)] = []
            for (name, s) in self.sessions {
                guard let at = s.askedAt, let d = self.desks.first(where: { $0.name == name }),
                      d.runtime == "claude", PromptCheck.bin(for: d) != nil else { continue }
                let known = self.movedOnPaths[name]
                asking.append((name, d, at, known?.at == at ? known?.path : nil))
            }
            self.movedOnPaths = self.movedOnPaths.filter { k, _ in asking.contains { $0.name == k } }
            guard !asking.isEmpty else { return }
            self.movedOnBusy = true
            DispatchQueue.global(qos: .utility).async {
                var found: [(name: String, at: Date, path: String?, wentOn: Bool)] = []
                for a in asking {
                    if MovedOn.settled(MovedOn.status(named: Reopen.title(of: a.desk)), since: a.at) {
                        found.append((a.name, a.at, a.path, true)); continue
                    }
                    guard let path = a.path ?? Reopen.claude(a.desk)?.path else { continue }
                    found.append((a.name, a.at, path, MovedOn.claude(path: path, since: a.at)))
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.movedOnBusy = false
                    for f in found {
                        if let p = f.path { self.movedOnPaths[f.name] = (f.at, p) }
                        guard let s = self.sessions[f.name],
                              MovedOn.clears(wentOn: f.wentOn, screen: s.screenText(lines: 60)) else { continue }
                        s.agentMovedOn(since: f.at)
                    }
                }
            }
        }
    }

    func watchDeskActivity() {
        watchMovedOn()
        activityTimer = Timer.inEveryMode(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            guard let self else { return }
            let said = self.doneSignals.read()
            if !said.isEmpty {
                for sig in said {
                    // By the name the desk started under: a rename doesn't
                    // reach the agent's environment until it restarts.
                    for (name, s) in self.sessions where s.desk.host == nil && DoneSignal.fileName(s.launchName ?? name) == sig.desk { s.noteSignal(sig.event, message: sig.message) }
                }
            }
            // From the machines remote desks run on: only that machine's desks.
            for (host, sig) in self.remote.drain() {
                for (name, s) in self.sessions where s.desk.host == host && DoneSignal.fileName(s.launchName ?? name) == sig.desk { s.noteSignal(sig.event, message: sig.message) }
            }
            var map: [String: DeskStatus] = [:]
            var waiting = 0
            let front = NSApp.isActive
            // Phones hear only once the Mac has gone untouched for a while.
            let phones = self.ui.pushOn && self.ui.inboxOn && !CommandLine.arguments.contains("--snapshot")
            // A hidden desk isn't in the inbox, so a phone has nowhere to go for it.
            let hiddenDesks = phones ? Set(self.desks.filter(\.hidden).map(\.name)) : []
            let idle = phones ? CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                                        eventType: CGEventType(rawValue: ~0)!) : 0
            var forPhones: [(desk: String, kind: WebPush.Kind)] = []
            for (name, s) in self.sessions where self.desks.contains(where: { $0.name == name }) {
                if s.onTurnStart == nil { s.onTurnStart = { [weak self, weak s] in if let s { self?.turnStarted(s) } } }
                s.dropRepaint()
                let a = s.activity
                // What to announce: a question only once it has stayed up a moment.
                let told = a == .blocked && s.desk.runtime == "claude" && MovedOn.holdsAlert(asked: s.askedAt) ? self.lastTold[name] ?? .quiet : a
                if self.ui.notifyDesks, !CommandLine.arguments.contains("--snapshot") {
                    // On screen means any place in the grid, not only the one with the keys.
                    let alert = NotifyRule.decide(from: self.lastTold[name] ?? .quiet, to: told, signaled: s.isSignaled,
                                                  appActive: front, deskVisible: self.slotIndex(of: s) != nil,
                                                  event: s.alertEvent, alerted: self.lastAlerted[name])
                    if alert != .silent { self.lastAlerted[name] = s.alertEvent ?? .distantPast }
                    self.notifier.deliver(alert, desk: name, activity: a, reason: s.detailLine)
                }
                if phones, !hiddenDesks.contains(name), let kind = PhoneRule.decide(activity: told, signaled: s.isSignaled, endedAsked: s.endedAsked,
                                                       event: s.alertEvent, alerted: self.phoneAlerted[name], idle: idle) {
                    self.phoneAlerted[name] = s.alertEvent
                    forPhones.append((name, kind))
                }
                self.lastActivity[name] = a
                self.lastTold[name] = told
                map[name] = DeskStatus(activity: a, lastOutput: s.lastOutput, running: s.started,
                                       memory: self.memory[name], news: self.inventoryNews[name] ?? 0,
                                       detail: s.started ? s.detailLine : nil,
                                       update: s.started ? self.agentBehind[name]?.note : nil,
                                       updateTip: s.started ? self.agentBehind[name]?.tip(agent: AgentOffer.shortName(s.desk.runtime)) : nil,
                                       cutOff: s.started && self.cutOff.contains(name),
                                       wrapUp: s.started ? self.wrapNotes[name] ?? 0 : 0)
                if self.wraps[name] != nil, a != .blocked { map[name]?.showWrapping() }
                if a == .ready || a == .blocked { waiting += 1 }
            }
            // Asleep: no session, but the row should say why it isn't running.
            // Awake again, however it was started: no longer asleep.
            if self.ui.sleeping.contains(where: { self.sessions[$0]?.started == true }) {
                self.ui.sleeping.removeAll { self.sessions[$0]?.started == true }
                self.ui.save()
            }
            for n in self.ui.sleeping where map[n] == nil { map[n] = DeskStatus(asleep: true) }
            for n in self.ui.wrappedUp.keys where map[n] == nil { map[n] = DeskStatus(detail: WrapUp.done) }
            // On another machine: say which, and whether it answered (RemoteDesk).
            for d in self.desks { if let h = d.host {
                var st = map[d.name] ?? DeskStatus()
                st.host = h
                st.unreachable = self.hostAnswers[h] == false
                map[d.name] = st
            } }
            if self.sidebar.tick % 85 == 0 { self.sleepIdleDesks(); self.runSchedules(); self.checkPullRequests(); self.checkSourcing(); self.probeQuota(); self.readWrapNotes(); self.checkSetup(); self.checkNewAgents() }
            if self.sidebar.tick % 6 == 0, !CommandLine.arguments.contains("--snapshot") { self.readHelpers() }
            if self.sidebar.tick % 3 == 0 { self.refreshActivity() }
            self.sidebar.tick &+= 1
            // Context and branch move slowly: every five seconds or so.
            if self.sidebar.tick % 14 == 0 { self.visible?.refreshHeaders() }
            // What a desk asked for with a card stays on its row and in the bar
            // until it's dealt with: a banner is gone in seconds.
            let shownDesks = Set(self.desks.filter { !$0.hidden }.map(\.name))
            let cards = Decision.all().filter { shownDesks.contains($0.desk) }, left = Notice.all().filter { shownDesks.contains($0.desk) }
            for n in left { map[n.desk, default: DeskStatus()].detail = "Reminder: " + n.text }
            for q in cards { map[q.desk, default: DeskStatus()].detail = "Asks: " + (q.keep.map { "keep “\($0.text)”?" } ?? q.question) }
            self.meter.setCards(cards.count + left.count)
            self.sidebar.status = map
            self.refreshTabs(map)
            self.meter.setCounts(DeskCounts.of(map.values.filter(\.running).map(\.activity)))
            for (name, s) in self.sessions { s.setMark(Mark(map[name] ?? DeskStatus())) }
            self.serveRemote(map)
            self.noteRunning()
            // A desk's notice reaches a phone the same way: once you've walked away, once per notice.
            let notices = Notice.all().filter { n in self.desks.contains { $0.name == n.desk && !$0.hidden } }
            if phones, idle >= PhoneRule.awayAfter {
                for n in notices where self.noticePhoned[n.desk] != n.time {
                    self.noticePhoned[n.desk] = n.time
                    forPhones.append((n.desk, .needs))
                }
            }
            // A rule to keep can wait: no phone notification for it.
            let asks = Decision.all().filter { q in q.keep == nil && self.desks.contains { $0.name == q.desk && !$0.hidden } }
            if phones, idle >= PhoneRule.awayAfter {
                for q in asks where self.noticePhoned["decision." + q.desk] != q.time {
                    self.noticePhoned["decision." + q.desk] = q.time
                    forPhones.append((q.desk, .needs))
                }
            }
            for p in forPhones { self.phonePush.send(p.kind, desk: p.desk, waiting: max(waiting + notices.count + asks.count, 1)) }
            if self.ui.dripOn {
                var acts: [String: DeskActivity] = [:]
                for (n, st) in map where st.running { acts[n] = st.activity }
                self.companion.update(acts, at: Date())
                self.drip.set(self.companion)
            }

            // The dock badge is the half that works when Coldfall is not the
            // front app, which is exactly when you have walked away from a desk.
            // Only when it changes: setting it each tick messages the Dock each time.
            let asking = waiting + notices.count + self.prShown.count
            let badge = asking > 0 ? "\(asking)" : nil
            if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
        }
    }

    /// Remember a desk's folder as it is now, at the start of a turn. Off
    /// the main thread: on a big repository it takes a moment.
    func snapshotTurn(_ s: DeskSession) {
        guard s.desk.runtime != "shell", !snapshotting.contains(s.desk.name) else { return }
        let name = s.desk.name, folder = s.desk.resolvedCwd
        snapshotting.insert(name)
        DispatchQueue.global(qos: .utility).async {
            let tree = Changes.snapshot(in: folder)
            DispatchQueue.main.async { [weak self, weak s] in
                self?.snapshotting.remove(name)
                if let tree { s?.turnBase = tree }
            }
        }
    }

    /// Changes: what the desk on screen changed in its folder, to read and
    /// comment on.
    @objc func openChanges() {
        if changes.isOpen { changes.close(); return }
        guard let name = waitingName ?? visible?.desk.name, let d = desks.first(where: { $0.name == name }) else { NSSound.beep(); return }
        changes.open(over: window, desk: d.name, folder: d.resolvedCwd, turnBase: sessions[d.name]?.turnBase)
    }

    /// Needs You: the desks stopped on a question, to answer from one place.
    @objc func openFeed() { feed.toggle(over: window) }

    /// Activity on the right, or off again: then the reader is as it was,
    /// docked, hidden or in its own window.
    @objc func toggleActivity() {
        ui.activityShown.toggle()
        ui.save()
        applyRightPane()
    }

    /// Whether the right-hand column has anything to show.
    var rightPaneShown: Bool {
        !ui.simple && (ui.activityShown || (!ui.readerHidden && !reader.poppedOut))
    }

    /// Put Activity or the reader in the right-hand column, or take the
    /// column away. Everything that changes either goes through here.
    func applyRightPane() {
        if ui.activityShown {
            if !reader.poppedOut { reader.removeFromSuperview() }
            if activity.superview !== readerPane { mount(activity, in: readerPane) }
            activity.restyle()
        } else {
            activity.removeFromSuperview()
            if !reader.poppedOut, reader.superview !== readerPane { mount(reader, in: readerPane) }
        }
        placeReaderPane(shown: rightPaneShown)
        strip.setActivity(ui.activityShown)
        refreshToggles()
        refreshActivity()
    }

    var activityShowing: Bool { ui.activityShown && activity.superview != nil && !readerPane.isHidden && !ui.simple }

    /// Fresh values for Activity, from what the controller already holds.
    /// Quota is read off the main thread every half minute.
    /// What waits on you and what desks are doing, for Activity and Drip's cards.
    func activityNow(_ now: Double) -> (needs: [ActivityModel.Need], busy: [ActivityModel.Busy]) {
        let needs: [ActivityModel.Need] = feedItems().map { it in
            let since = it.noticeAt ?? sessions[it.desk]?.lastOutput?.timeIntervalSince1970
            if let p = it.prompt {
                let what = ([p.question] + p.context.prefix(2)).filter { !$0.isEmpty }.joined(separator: "\n")
                return ActivityModel.Need(desk: it.desk, what: what, options: ActivityModel.options(p), since: since, prompt: p)
            }
            let first = it.tail.split(separator: "\n", omittingEmptySubsequences: true).last.map(String.init) ?? ""
            // A desk's own note is its words alone; the card says whose it is.
            let what = (it.notice || it.memory != nil ? [it.tail] : [it.reason, first]).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            return ActivityModel.Need(desk: it.desk, what: what.isEmpty ? "Waiting on you" : what, options: [], since: since,
                                      isDesk: desks.contains { $0.name == it.desk }, kind: FeedPanel.kind(it))
        }
        // A desk that left a reminder may well be working.
        let waiting = Set(needs.filter(\.waits).map(\.desk))
        let busy: [ActivityModel.Busy] = desks.compactMap { d in
            guard !d.hidden, !waiting.contains(d.name), let s = sessions[d.name], s.started,
                  lastActivity[d.name] == .working else { return nil }
            let working = helperLists[d.name]?.filter { $0.working(now: now) }.count ?? 0
            return ActivityModel.Busy(desk: d.name, doing: s.detailLine ?? "Working", model: DeskState.load(d.name)?.model,
                                      helpers: working, since: s.lastOutput?.timeIntervalSince1970)
        }
        return (needs, busy)
    }

    /// What drops from the notch when you point at Drip.
    func dripHand() -> DripCards.Hand {
        let a = activityNow(Date().timeIntervalSince1970)
        let finished: [(desk: String, what: String)] = desks.compactMap { d in
            guard !d.hidden, let s = sessions[d.name], s.started, lastActivity[d.name] == .ready else { return nil }
            return (d.name, s.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Has an answer for you")
        }
        return DripCards.deal(needs: a.needs, finished: finished, busy: a.busy)
    }

    func refreshActivity() {
        guard activityShowing else { return }
        let now = Date().timeIntervalSince1970
        let (needs, busy) = activityNow(now)
        let helpers = ActivityModel.helpers(helperLists, now: now)
        if !activityLimitsBusy, Date().timeIntervalSince(activityLimitsAt) > 30 {
            activityLimitsBusy = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let l = Limits.all().sorted { ($0.liveWeekPct ?? 0) > ($1.liveWeekPct ?? 0) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.activityLimits = l; self.activityLimitsAt = Date(); self.activityLimitsBusy = false
                    self.refreshActivity()
                }
            }
        }
        activity.update(needs: needs, busy: busy, helpers: helpers, limits: activityLimits, now: now)
    }
}
