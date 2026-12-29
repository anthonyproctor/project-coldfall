// Memory, sleep, and desks on other machines.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// Put to sleep every desk that has earned it (see Hibernate). Checked
    /// every half minute; off unless Settings names a time.
    func sleepIdleDesks() {
        guard ui.sleepIdleMinutes > 0, !CommandLine.arguments.contains("--snapshot") else { return }
        let now = Date(), after = TimeInterval(ui.sleepIdleMinutes * 60)
        let was = ui.sleeping
        for d in desks {
            guard let s = sessions[d.name], slotIndex(of: s) == nil, !(peek.isOpen && peek.desk == d.name) else { continue }
            let f = Hibernate.Facts(runtime: d.runtime, resumes: d.resumesItself, running: s.started, visible: s.isVisible,
                                    activity: s.activity, lastOutput: s.lastOutput, lastKey: s.lastKey,
                                    panes: s.panes.count, draft: s.holdsDraft)
            guard Hibernate.shouldSleep(f, now: now, after: after) else { continue }
            if !ui.sleeping.contains(d.name) { ui.sleeping.append(d.name) }
            // Ended the way Stop Desk ends it, but not a "stopped" desk to
            // reopen: it is still yours, just resting.
            sessions.removeValue(forKey: d.name)
            memory.removeValue(forKey: d.name)
            s.terminateAll()
        }
        ui.sleeping.removeAll { n in !desks.contains { $0.name == n } }
        if ui.sleeping != was { ui.save() }     // not every half minute regardless
    }
    func watchDeskMemory() {
        memoryTimer = Timer.inEveryMode(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Tailscale can come up after Coldfall, or change address.
            self.applyInbox()
            let roots = self.sessions.mapValues(\.pids)
            // Nothing running: nothing to show, rather than the last numbers.
            guard !roots.isEmpty else { self.memory = [:]; return }
            // One reading at a time; and in the background (nobody looking at
            // the rail) every other tick is enough.
            guard !self.memoryBusy else { return }
            self.memoryTick &+= 1
            if !NSApp.isActive, self.memoryTick % 2 == 1 { return }
            self.memoryBusy = true
            DispatchQueue.global(qos: .utility).async {
                let rows = ProcessTree.read()
                var m: [String: String] = [:]
                for (name, pids) in roots {
                    let kb = pids.reduce(0) { $0 + ProcessTree.totalKB(root: $1, in: rows) }
                    if let l = ProcessTree.label(kb: kb) { m[name] = l }
                }
                DispatchQueue.main.async {
                    self.memoryBusy = false
                    // Only desks still running the same processes: one stopped,
                    // renamed or restarted meanwhile keeps no stale number.
                    self.memory = m.filter { name, _ in self.sessions[name].map { $0.pids == roots[name] } ?? false }
                }
            }
        }
    }

    /// Ask each host every 30 seconds whether it answers (a connection to its
    /// ssh port, 4 seconds at most), off the main thread, one round at a time.
    func watchHosts() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        checkHosts()
        hostTimer = Timer.inEveryMode(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.checkHosts() }
    }

    func checkHosts() {
        let hosts = Set(desks.compactMap(\.host))
        guard !hosts.isEmpty, !hostBusy else { return }
        hostBusy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var out: [String: Bool] = [:]
            for h in hosts {
                let a = RemoteDesk.address(h)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
                p.arguments = ["-z", "-G", "4", a.host, String(a.port)]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                out[h] = (try? p.run()) != nil && { p.waitUntilExit(); return p.terminationStatus == 0 }()
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.hostBusy = false
                self.hostAnswers = out
                self.remote.keep(out)
                // Transcripts of the Claude desks on each machine that answered, for the phone and usage.
                var folders: [String: [String]] = [:]
                for d in self.desks where d.runtime == "claude" { if let h = d.host, out[h] == true { folders[h, default: []].append(d.cwd ?? "~") } }
                self.remote.mirror(folders)
            }
        }
    }

    func watchMacMemory() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        readMacMemory()
        macTimer = Timer.inEveryMode(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.readMacMemory() }
    }

    func readMacMemory() {
        guard !macBusy else { return }
        macBusy = true
        let roots = sessions.mapValues(\.pids)
        var tracker = leftovers
        // Each running desk's agent command, to see whether it runs an older
        // build than the one installed (AgentBuild).
        let bins = sessions.compactMapValues { $0.started ? PromptCheck.bin(for: $0.desk) : nil }
        // Held desks started by an earlier Coldfall: cut off from the home network (LocalNetwork).
        let pending = (ui.restartAfterUpdate?.desks ?? []) + (ui.restartAsked?.desks ?? [])
        let heldNames = sessions.filter { $0.value.started && $0.value.desk.host == nil }.map(\.key)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let stats = MacMemory.read()
            let procs = MacMemory.readProcesses()
            var installed: [String: String] = [:]
            var behind: [String: AgentBuild.Behind] = [:]
            for (name, bin) in bins {
                guard let pids = roots[name] else { continue }
                if installed[bin] == nil { installed[bin] = DeskConfig.which(bin).map(AgentBuild.resolve) }
                if let path = installed[bin], let b = AgentBuild.check(roots: pids, procs: procs, installed: path) { behind[name] = b }
            }
            let app = LocalNetwork.responsible(for: getpid()), keeper = Keeper.pid()
            let cut = Set(heldNames.filter { name in
                Holder.heldPid(desk: name).map { LocalNetwork.cutOff(desk: LocalNetwork.responsible(for: $0), app: app, keeper: keeper) } ?? false
            })
            // Only while there are desks to restart.
            let ps = pending.isEmpty ? "" : LocalNetwork.readCommands()
            let jobs = Set(pending.filter { n in LocalNetwork.hasJobs(roots: roots[n] ?? [], ps: ps) })
            tracker.observe(procs, desks: roots)
            let adrift = tracker.adrift(procs, desks: roots)
            let owners = MacMemory.owners(procs, desks: roots, adopted: adrift)
            var started: [String: Int] = [:]
            let rows = procs.map { ProcessTree.Row(pid: $0.pid, ppid: $0.ppid, rssKB: $0.rssKB) }
            for (name, pids) in roots {
                started[name] = MacMemory.started(roots: pids, in: procs).reduce(0) { $0 + ProcessTree.totalKB(root: $1, in: rows) }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.macBusy = false
                self.leftovers = tracker
                self.agentBehind = behind.filter { name, _ in self.sessions[name].map { $0.pids == roots[name] } ?? false }
                // Restarted since this reading: it says nothing about the new one.
                self.cutOff = cut.filter { n in self.sessions[n].map { $0.started && $0.pids == roots[n] } ?? false }
                self.restartCutOff(jobs: jobs)
                self.restartAskedDesks(jobs: jobs, read: Set(pending))
                self.applyMacMemory(stats: stats, owners: owners, started: started)
            }
        }
    }

    func applyMacMemory(stats: MacMemory.Stats?, owners: [MacMemory.Owner], started: [String: Int], now: Date = Date()) {
        macStats = stats; macOwners = owners; macStarted = started
        let was = macLevel
        macLevel = stats.map(MacMemory.level) ?? .fine
        if macLevel == .critical { criticalSince = criticalSince ?? now } else { criticalSince = nil }
        // Recovered: the next time it runs short is a new warning.
        if macLevel < .critical { memoryCardDismissed = false }
        let chrome = owners.first { !$0.isDesk && $0.name == "Google Chrome" }?.kb
        meter.setMac(stats.map { MacMemory.line($0, chromeKB: chrome) }, level: macLevel)
        strip.memoryAlert = macLevel
        if macLevel != was || feed.isOpen { feed.refresh(force: true) }
        memoryWindow.update(stats: stats, rows: memoryRows(), log: healLog)
        heal(now: now)
    }

    func memoryRows() -> [MemoryWindow.Row] {
        let apps = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL?.deletingPathExtension().lastPathComponent })
        return macOwners.filter { $0.kb >= 20 * 1024 }.map { o in
            var r = MemoryWindow.Row(owner: o)
            if o.isDesk, !o.leftBehind, let s = sessions[o.name], let d = desks.first(where: { $0.name == o.name }) {
                r.startedKB = macStarted[o.name] ?? 0
                r.canSleep = d.resumesItself && s.started && slotIndex(of: s) == nil && deskWindows[o.name] == nil
            }
            r.canQuit = !o.isDesk && apps.contains(o.name) && o.name != "Project Coldfall" && o.name != "Finder"
            if memoryDemo {
                r.startedKB = o.isDesk ? macStarted[o.name] ?? 0 : 0
                r.canSleep = o.isDesk && !o.leftBehind
                r.canQuit = !o.isDesk && ["Google Chrome", "Google Drive"].contains(o.name)
            }
            return r
        }
    }

    func openMemory() {
        memoryWindow.show(stats: macStats, rows: memoryRows(), log: healLog)
        if macStats == nil { readMacMemory() }
    }

    /// Needs You's card while the Mac is almost out: who to look at, and the
    /// buttons for the biggest desk.
    func memoryCard() -> [FeedPanel.Item] {
        guard macLevel == .critical, !memoryCardDismissed, let s = macStats else { return [] }
        let top = macOwners.first
        var fixes: [FeedPanel.Item.Fix] = []
        if let r = memoryRows().first(where: { $0.owner.isDesk }) {
            if r.owner.leftBehind { fixes.append(.init(title: "End What \(r.owner.name) Left Running", action: .endLeftovers(r.owner.name))) }
            if let l = ProcessTree.label(kb: r.startedKB) { fixes.append(.init(title: "Stop What \(r.owner.name) Started (\(l))", action: .stopStarted(r.owner.name))) }
            if r.canSleep { fixes.append(.init(title: "Sleep \(r.owner.name)", action: .sleep(r.owner.name))) }
        }
        var text = MacMemory.warning(s, top: top)
        if let l = healLog.last { text += " Done so far: " + l }
        return [FeedPanel.Item(desk: MemoryWindow.card, runtime: "shell", icon: nil, reason: "is almost out",
                               prompt: nil, tail: text, unread: "", memory: fixes)]
    }

    /// A button pressed (memory window or card). The ones that end programs
    /// say what they will end first.
    func memoryAction(_ a: MemoryWindow.Action) {
        switch a {
        case .sleep(let n):
            putToSleep(n)
        case .stopStarted(let n):
            guard let s = sessions[n] else { return }
            let procs = MacMemory.readProcesses()
            let rows = procs.map { ProcessTree.Row(pid: $0.pid, ppid: $0.ppid, rssKB: $0.rssKB) }
            let tops = MacMemory.started(roots: s.pids, in: procs)
            let ending = tops.flatMap { ProcessTree.descendants(of: $0, in: rows) }
            guard !ending.isEmpty else { return }
            let names = Set(procs.filter { ending.contains($0.pid) && !MacMemory.isShellPath($0.path) }
                .map { ($0.path as NSString).lastPathComponent }).sorted()
            guard confirmEnd("Stop what \(n) started?", names: names,
                             note: "The agent and its conversation keep going. If it was using one of these, it will see it stop.") else { return }
            for t in tops { ProcessTree.end(ProcessTree.descendants(of: t, in: rows)) }
            healLog.append("ended what \(n) started (\(names.prefix(3).joined(separator: ", "))).")
        case .endLeftovers(let n):
            let procs = MacMemory.readProcesses()
            let rows = procs.map { ProcessTree.Row(pid: $0.pid, ppid: $0.ppid, rssKB: $0.rssKB) }
            let tops = leftovers.adrift(procs, desks: sessions.mapValues(\.pids)).filter { $0.value == n }.map(\.key)
            guard !tops.isEmpty else { return }
            let names = Set(procs.filter { tops.contains($0.pid) }.map { ($0.path as NSString).lastPathComponent }).sorted()
            guard confirmEnd("End what \(n) left running?", names: names, note: "\(n) has stopped; these kept going without it.") else { return }
            for t in tops { ProcessTree.end(ProcessTree.descendants(of: t, in: rows)) }
            healLog.append("ended what \(n) left running (\(names.prefix(3).joined(separator: ", "))).")
        case .quit(let name):
            let apps = NSWorkspace.shared.runningApplications.filter {
                $0.bundleURL?.deletingPathExtension().lastPathComponent == name && $0.processIdentifier != getpid()
            }
            guard !apps.isEmpty else { return }
            let al = NSAlert()
            al.messageText = "Quit \(name)?"
            al.informativeText = "It's asked to quit as ⌘Q would, so it can save first, or ask you."
            al.addButton(withTitle: "Quit"); al.addButton(withTitle: "Cancel")
            guard al.runModal() == .alertFirstButtonReturn else { return }
            apps.forEach { $0.terminate() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.readMacMemory() }
    }

    func confirmEnd(_ title: String, names: [String], note: String) -> Bool {
        let al = NSAlert()
        al.messageText = title
        al.informativeText = "Ends " + (names.isEmpty ? "its programs" : names.prefix(6).joined(separator: ", ")) + ". " + note
        al.addButton(withTitle: "End Them"); al.addButton(withTitle: "Cancel")
        return al.runModal() == .alertFirstButtonReturn
    }

    /// Put a desk to sleep as idle sleep does: it ends, keeps its moon, and
    /// picks its conversation up when opened.
    func putToSleep(_ name: String) {
        guard let s = sessions[name], let d = desks.first(where: { $0.name == name }), d.resumesItself else { return }
        if !ui.sleeping.contains(name) { ui.sleeping.append(name); ui.save() }
        sessions.removeValue(forKey: name)
        memory.removeValue(forKey: name)
        s.terminateAll()
        if let kb = macOwners.first(where: { $0.isDesk && $0.name == name })?.kb, let l = ProcessTree.label(kb: kb) {
            healLog.append("put \(name) to sleep (\(l)).")
        } else { healLog.append("put \(name) to sleep.") }
    }

    /// With the switches on, one step a minute once the Mac has been
    /// critical for three (see MemoryHeal), and a card saying what was done.
    func heal(now: Date) {
        guard ui.memorySleep || ui.memoryLeftovers,
              MemoryHeal.due(level: macLevel, criticalSince: criticalSince, lastStep: lastHeal, now: now) else { return }
        var sleepable: Set<String> = []
        for d in desks {
            guard let s = sessions[d.name], slotIndex(of: s) == nil, !(peek.isOpen && peek.desk == d.name) else { continue }
            let f = Hibernate.Facts(runtime: d.runtime, resumes: d.resumesItself, running: s.started, visible: s.isVisible,
                                    activity: s.activity, lastOutput: s.lastOutput, lastKey: s.lastKey,
                                    panes: s.panes.count, draft: s.holdsDraft)
            if Hibernate.shouldSleep(f, now: now, after: MemoryHeal.idle) { sleepable.insert(d.name) }
        }
        guard let step = MemoryHeal.next(owners: macOwners, sleepable: sleepable,
                                         leftoversOn: ui.memoryLeftovers, sleepOn: ui.memorySleep) else { return }
        lastHeal = now
        switch step {
        case .sleep(let n):
            putToSleep(n)
        case .endLeftovers(let n):
            let procs = MacMemory.readProcesses()
            let rows = procs.map { ProcessTree.Row(pid: $0.pid, ppid: $0.ppid, rssKB: $0.rssKB) }
            let tops = leftovers.adrift(procs, desks: sessions.mapValues(\.pids)).filter { $0.value == n }.map(\.key)
            let names = Set(procs.filter { tops.contains($0.pid) }.map { ($0.path as NSString).lastPathComponent }).sorted()
            DispatchQueue.global(qos: .utility).async { for t in tops { ProcessTree.end(ProcessTree.descendants(of: t, in: rows)) } }
            healLog.append("ended what \(n) left running (\(names.prefix(3).joined(separator: ", "))).")
        }
        healLog = Array(healLog.suffix(10))
        memoryCardDismissed = false
        feed.refresh(force: true)
    }
}
