// The cards in Needs You.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    // MARK: - Family Connector

    /// Running agent desks to draft a reply with. A desk that isn't running
    /// would drop the request while it starts, so only running ones.
    func draftMenu(for it: Connector.Item, at view: NSView) {
        let m = NSMenu()
        let names = desks.filter { !$0.hidden && $0.runtime != "shell" && sessions[$0.name] != nil }.map(\.name)
        if names.isEmpty {
            let none = NSMenuItem(title: "Start a desk first, then draft with it", action: nil, keyEquivalent: "")
            none.isEnabled = false
            m.addItem(none)
        }
        for n in names {
            let item = NSMenuItem(title: n, action: #selector(draftWith(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [n, it.id]
            m.addItem(item)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    /// Type Coldfall's fixed request into that desk, unsent, and show it.
    /// Their words aren't in it; the desk reads them through Connector.
    @objc func draftWith(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              let s = sessions[pair[0]], let text = Connector.draftRequest(ask: pair[1], desk: pair[0]) else { return }
        if case .blocked = s.activity {
            let a = NSAlert()
            a.messageText = "\(pair[0]) is waiting on a question of its own"
            a.informativeText = "Answer it first, then draft with it. Nothing was typed."
            a.runModal()
            return
        }
        feed.close()
        showDesk(named: pair[0])
        s.typeOnBehalf(Connector.typedUnsent(text))
    }

    /// A question to someone, written here, put in Connector's outbox. It
    /// carries "coldfall" as the agent and waits for a press in Connector.
    @objc func askThroughConnector() {
        guard case .connected = connector.state else {
            let a = NSAlert()
            a.messageText = "Family Connector isn't reachable"
            a.informativeText = connector.summary
            a.addButton(withTitle: "OK")
            a.addButton(withTitle: "Open Connector")
            if a.runModal() == .alertSecondButtonReturn { ConnectorWatch.open(nil) }
            return
        }
        let circles = connector.circles.filter(\.aiHelp)
        guard !circles.isEmpty else {
            let a = NSAlert()
            a.messageText = "No circle lets agents ask"
            a.informativeText = "Turn on AI help for a circle in the Connector app, then ask from here."
            a.runModal()
            return
        }
        let circlePop = NSPopUpButton()
        for c in circles { circlePop.addItem(withTitle: c.name.isEmpty ? "(unnamed circle)" : c.name) }
        let personPop = NSPopUpButton()
        func fillPeople() {
            personPop.removeAllItems()
            personPop.addItem(withTitle: "Everyone in the circle")
            for p in circles[max(0, circlePop.indexOfSelectedItem)].people { personPop.addItem(withTitle: p.name) }
        }
        fillPeople()
        let box = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: 96))
        box.isRichText = false
        box.font = .systemFont(ofSize: 13)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 96))
        scroll.documentView = box
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Circle"), circlePop],
                                      [NSTextField(labelWithString: "To"), personPop]])
        grid.rowSpacing = 8
        let stack = NSStackView(views: [grid, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 340, height: 170)
        let a = NSAlert()
        a.messageText = "Ask through the Family Connector"
        a.informativeText = "It goes to Connector's outbox, labelled as from Coldfall, and waits there until you press Send."
        a.accessoryView = stack
        a.addButton(withTitle: "Put in Outbox")
        a.addButton(withTitle: "Cancel")
        let watcher = CircleChange { fillPeople() }
        circlePop.target = watcher
        circlePop.action = #selector(CircleChange.changed)
        a.window.initialFirstResponder = box
        let answer = a.runModal()
        _ = watcher
        guard answer == .alertFirstButtonReturn else { return }
        let text = box.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let c = circles[max(0, circlePop.indexOfSelectedItem)]
        var params: [String: Any] = ["circle": c.id, "text": String(text.prefix(4000))]
        let k = personPop.indexOfSelectedItem
        if k > 0, c.people.indices.contains(k - 1) { params["to"] = c.people[k - 1].id }
        connector.request("ask_create", params) { note in
            if let note {
                let e = NSAlert(); e.messageText = "Connector didn't take it"; e.informativeText = note; e.runModal()
            } else {
                ConnectorWatch.open(nil)
            }
        }
    }

    /// The desks waiting on an answer, longest wait first, each with the
    /// question read off its screen.
    func feedItems() -> [FeedPanel.Item] {
        sidebar.waiting.compactMap { name in
            guard let s = sessions[name], s.isBlocked, let d = desks.first(where: { $0.name == name }), !d.hidden else { return nil }
            let screen = s.screenText(lines: 60)
            let tail = screen.split(separator: "\n", omittingEmptySubsequences: true).suffix(10).joined(separator: "\n")
            return FeedPanel.Item(desk: name, runtime: d.runtime, icon: d.icon, reason: s.reason,
                                  prompt: choices(of: s, on: screen), tail: tail,
                                  unread: PromptCheck.unread(stamp(of: s), read: ui.choicesRead))
        } + decisionCards() + Notice.all().compactMap { n in
            guard let d = desks.first(where: { $0.name == n.desk }), !d.hidden else { return nil }
            let stayed = n.text.hasPrefix(WrapUp.stayed(n.desk))
            return FeedPanel.Item(desk: n.desk, runtime: d.runtime, icon: d.icon, reason: stayed ? "stayed open" : "left you a reminder",
                                  prompt: nil, tail: n.text,
                                  unread: stayed ? "Stop it when you're ready." : "It stays until you dismiss it or a day passes, even if the desk is stopped.",
                                  notice: true, noticeAt: n.time, stayedOpen: stayed)
        } + relayCards() + memoryCard() + setupCard() + newAgentCards() + sourcingCards() + prShown.compactMap { a in
            guard let d = desks.first(where: { $0.name == a.desk }), !d.hidden else { return nil }
            return FeedPanel.Item(desk: a.desk, runtime: d.runtime, icon: d.icon, reason: a.headline,
                                  prompt: nil, tail: a.detail, unread: "", pr: a)
        }
    }

    func newAgentCards() -> [FeedPanel.Item] {
        newAgents.map { a in
            FeedPanel.Item(desk: a.agent.name, runtime: a.agent.runtime, icon: nil, reason: "is a new agent with no desk", prompt: nil, tail: a.text,
                           unread: "", sourcing: .init(key: a.key, buttons: ["Add Desk", "Not Now"]), newAgent: true)
        }
    }

    /// Every minute, in the background, never twice at once.
    func checkNewAgents() {
        guard !CommandLine.arguments.contains("--snapshot"), !newAgentsBusy else { return }
        newAgentsBusy = true
        let had = ui.agentsKnown, now = desks
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = NewAgents.look(folders: NewAgents.folders(now), known: had, desks: now)
            DispatchQueue.main.async {
                guard let self else { return }
                self.newAgentsBusy = false
                // Something was settled while it looked: the next look says what's left.
                guard self.ui.agentsKnown == had else { return }
                if r.known != had { self.ui.agentsKnown = r.known; self.ui.save() }
                guard r.found != self.newAgents else { return }
                let before = Set(self.newAgents.map(\.key))
                self.newAgents = r.found
                if let a = r.found.first(where: { !before.contains($0.key) }), self.ui.notifyDesks {
                    self.notifier.notice(id: "newagent", title: "New agent: \(a.agent.name)", body: "It has no desk yet. Needs You can add one.")
                } else if r.found.isEmpty { self.notifier.clear(id: "newagent") }
                if self.feed.isOpen { self.feed.refresh(force: false) }
            }
        }
    }

    /// Add its desk and open it, or don't ask about it again.
    func settleNewAgent(_ a: NewAgents.Found, add: Bool) {
        if add {
            guard !desks.contains(where: { $0.name == a.agent.name }) else { return }
            var d = Discovery.desk(from: a.agent, cwd: a.folder)
            // In with the others that work in that folder, when they share a group.
            let groups = Set(desks.filter { $0.runtime != "shell" && $0.resolvedCwd == a.folder }.map(\.group))
            if groups.count == 1, let g = groups.first { d.group = g }
            desks.append(d)
            guard persist() else { return }
            desks = DeskOrder.grouped(desks)
        }
        ui.agentsKnown = NewAgents.settled(a, in: ui.agentsKnown)
        ui.save()
        newAgents.removeAll { $0 == a }
        if newAgents.isEmpty { notifier.clear(id: "newagent") }
        guard add else { return }
        refreshRail(); installMenu()
        showDesk(named: a.agent.name)
    }

    func setupCard() -> [FeedPanel.Item] {
        let f = ui.setup.shown(now: Date().timeIntervalSince1970)
        return f.isEmpty ? [] : [FeedPanel.Item(desk: SetupCheck.card, runtime: "claude", icon: nil, reason: "has something to look at",
                                                prompt: nil, tail: SetupCheck.cardText(f), unread: "", setup: f)]
    }

    /// When Claude Code has updated, and once a day: asked every ten minutes,
    /// in the background, never twice at once. Off until turned on.
    func checkSetup(force: Bool = false) {
        guard ui.setup.on, !CommandLine.arguments.contains("--snapshot"), !setupBusy,
              force || Date().timeIntervalSince(setupLast) >= 600 else { return }
        setupLast = Date()
        let mine = desks.filter { !$0.hidden && $0.runtime == "claude" && $0.host == nil && $0.claudeAccount() == nil }
        guard !mine.isEmpty else { return }
        let state = ui.setup
        let running = mine.filter { sessions[$0.name]?.started == true }.map { Reopen.title(of: $0) }
        let folders = mine.map(\.resolvedCwd)
        setupBusy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let version = DeskConfig.which("claude").flatMap { AgentVersions.version(of: $0) }
            var result: SetupCheck.Result?
            if force || state.due(version: version, at: Date().timeIntervalSince1970) {
                let live = Helpers.sessions()
                result = SetupCheck.run(claude: (Resume.claudeProjectsRoot as NSString).deletingLastPathComponent, folders: folders,
                                        conversations: running.compactMap { live[$0] }.map { Helpers.transcript(session: $0.id, cwd: $0.cwd) },
                                        notesFrom: state.notesFrom)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.setupBusy = false
                guard self.ui.setup.on, let result else { return }
                let now = Date().timeIntervalSince1970
                let before = Set(self.ui.setup.shown(now: now).map(\.id))
                self.ui.setup.take(result, version: version, now: now)
                self.ui.save()
                let after = self.ui.setup.shown(now: now)
                if after.isEmpty { self.notifier.clear(id: "setup") }
                else if let new = after.first(where: { !before.contains($0.id) }), self.ui.notifyDesks {
                    self.notifier.notice(id: "setup", title: "Your Claude setup has something to look at", body: new.title)
                }
                if self.feed.isOpen { self.feed.refresh(force: false) }
            }
        }
    }

    /// Every ten minutes, in the background, never twice at once: how often
    /// each running Claude desk's conversation was summarised this week.
    /// Follows the same switches as the question on reopening a desk.
    func readWrapNotes() {
        guard !CommandLine.arguments.contains("--snapshot"), !wrapBusy, Date().timeIntervalSince(wrapLast) >= 600 else { return }
        wrapLast = Date()
        guard ui.offerFreshStart else { wrapNotes = [:]; return }
        let could = desks.filter { d in
            !d.hidden && d.runtime == "claude" && d.host == nil && !d.alwaysResume && d.freshCommand() != nil && d.claudeAccount() == nil
        }
        let asked = could.filter { sessions[$0.name]?.started == true }.map { (name: $0.name, title: Reopen.title(of: $0)) }
        // Desks that aren't running, for when they're opened next.
        let closed = could.filter { sessions[$0.name]?.started != true }, had = ui.summarised
        guard !could.isEmpty else { wrapNotes = [:]; return }
        wrapBusy = true
        let reader = wrapReader
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let live = Helpers.sessions()
            var counts: [String: Int] = [:], paths: Set<String> = [], kept: [String: WrapNote.Remembered] = [:]
            for d in asked {
                guard let s = live[d.title] else { continue }
                let p = Helpers.transcript(session: s.id, cwd: s.cwd)
                paths.insert(p)
                let n = reader.count(p)
                counts[d.name] = n
                kept[d.name] = WrapNote.Remembered(path: p, count: n, used: Date().timeIntervalSince1970)
            }
            reader.keep(paths)
            // A few each time: a long conversation takes seconds to read.
            for d in closed.filter({ WrapNote.needsCount(had[$0.name]) }).prefix(3) {
                kept[d.name] = WrapNote.count(closed: d) ?? WrapNote.Remembered(path: "", count: 0, used: Date().timeIntervalSince1970)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.wrapBusy = false
                // Turned off, or a desk stopped, while this was reading.
                guard self.ui.offerFreshStart else { self.wrapNotes = [:]; return }
                for (name, k) in kept where self.deskIndex(name) != nil { self.ui.summarised[name] = k }
                if !kept.isEmpty { self.ui.save() }
                self.applyWrapNotes(counts.filter { self.sessions[$0.key]?.started == true })
            }
        }
    }

    func applyWrapNotes(_ counts: [String: Int], now: Double = Date().timeIntervalSince1970) {
        var next: [String: Int] = [:]
        for (name, n) in counts {
            let d = WrapNote.decide(count: n, notedAt: ui.wrapNoted[name], now: now)
            // Its two days begin when there is someone to see it.
            if d.starts {
                guard NSApp.isActive, lastActivity[name] != .working, lastActivity[name] != .blocked else { continue }
                ui.wrapNoted[name] = now
                ui.save()
            }
            if d.show { next[name] = n }
        }
        wrapNotes = next
    }

    /// The menu's Wrap Up for a Fresh Start: the same as Stop Desk's Wrap Up
    /// & Stop, asked about first since it types into the desk.
    func wrapUpDesk(_ i: Int) {
        guard desks.indices.contains(i), let s = sessions[desks[i].name], s.started else { return }
        let d = desks[i]
        let q = WrapNote.question(desk: d.name, count: wrapNotes[d.name] ?? 0)
        let a = NSAlert()
        a.messageText = q.title
        a.informativeText = q.body
        a.addButton(withTitle: "Wrap Up")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn, sessions[d.name] === s else { return }
        wrapUp(d, s)
    }

    /// Press an option in a waiting desk. Only while it is still asking,
    /// its agent is there, and that option is still what its screen offers.
    /// Nil when pressed; otherwise why not.
    func answer(desk name: String, asked: Prompt, with option: Prompt.Option) -> String? {
        guard let s = sessions[name], s.agentAlive() else { return "\(name) isn't running." }
        guard s.isBlocked else { return "\(name) isn't asking anything now." }
        guard let key = Prompt.key(for: option, of: asked, on: s.screenText(lines: 60)) else {
            return "Its question has changed. Open the desk to answer."
        }
        // The screen takes a moment to move on. A second click in that moment
        // would type into whatever comes next, so it does nothing.
        if let l = lastAnswer[name], l.asked == asked, Date().timeIntervalSince(l.at) < 3 { return nil }
        lastAnswer[name] = (asked, Date())
        s.typeOnBehalf(key)
        return nil
    }
}
