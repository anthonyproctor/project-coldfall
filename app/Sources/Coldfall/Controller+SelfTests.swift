// Trying the running app from the command line, in a throwaway home.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// The live flags: `--split`, `--beside` and the self-tests.
    func runSelfTests() {
        // `--split` outside a snapshot: a shell split in the startup desk
        // once it is up. For trying a split without a click.
        if !CommandLine.arguments.contains("--snapshot"), CommandLine.arguments.contains("--split") {
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                guard self.visible?.started == true else { return }
                t.invalidate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.splitRight() }
            }
        }
        // `--beside <desk>` outside a snapshot: open that desk next to the
        // startup one once it is up. For trying two desks without a click.
        if !CommandLine.arguments.contains("--snapshot"),
           let b = CommandLine.arguments.firstIndex(of: "--beside"), b + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[b + 1].split(separator: ",").map(String.init)
            // Once a desk is on screen to be beside (the launch screen waits
            // on Start first); given up on after half a minute.
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                // The launch screen waits on Start: press it.
                guard self.visible?.started == true else { if tries == 2 { self.startWaiting() }; return }
                t.invalidate()
                for name in names { if let i = self.deskIndex(name) { self.openBeside(i) } }
            }
        }
        // `--tabs-selftest a,b`: once a desk is up, start those beside it and
        // move the tabs about by real drags (to the front, into a group, out
        // of it), printing the row after each step. For a throwaway home; it
        // quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--tabs-selftest"), g + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[g + 1].split(separator: ",").map(String.init)
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                guard self.visible?.started == true else { if tries == 2 { self.startWaiting() }; return }
                t.invalidate()
                for name in names { if let i = self.deskIndex(name) { self.openBeside(i) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.tabsSelfTest() }
            }
        }
        // `--wrap-selftest a,b`: start those desks, wrap each up as the button
        // does, print how each goes, then open the first again and press Start
        // Fresh. For a throwaway home with stand-in agents; it quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--wrap-selftest"), g + 1 < CommandLine.arguments.count {
            wrapSelfTest(CommandLine.arguments[g + 1].split(separator: ",").map(String.init))
        }
        // `--newagent-selftest <file>`: look once, put that agent file in the
        // first desk's folder, look again, add its desk. Throwaway homes only.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--newagent-selftest"), g + 1 < CommandLine.arguments.count, let dir = desks.first?.resolvedCwd {
            let file = CommandLine.arguments[g + 1]
            var n = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                n += 1
                func say(_ s: String) { print("\(s): cards \(self.newAgentCards().map(\.desk)), known \(self.ui.agentsKnown.values.map(\.count)), desks \(self.desks.map(\.name)), shown \(self.visible?.desk.name ?? "-")"); fflush(stdout) }
                if n == 2 { self.checkNewAgents() }
                if n == 4 {
                    say("first look")
                    let to = dir + "/.claude/agents/" + (file as NSString).lastPathComponent
                    try? FileManager.default.copyItem(atPath: file, toPath: to)
                    try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: to)
                    self.checkNewAgents()
                }
                if n == 6 { say("file added"); if let a = self.newAgents.first { self.settleNewAgent(a, add: true) } }
                if n == 8 { say("desk added"); self.checkNewAgents() }
                if n == 10 { say("looked again"); exit(0) }
            }
        }
        // `--assistant-selftest "question"`: open the panel, ask that, and print
        // each change, then check that closing the panel while
        // Coldfall is hidden leaves it running. For a throwaway home with a stand-in `claude` on PATH.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--assistant-selftest"), g + 1 < CommandLine.arguments.count {
            let q = CommandLine.arguments[g + 1]
            var last = "", n = 0
            Timer.inEveryMode(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self else { return }
                n += 1
                if n == 1 { print("shortcut given: \(self.askKey.set(GlobalKey.choices[1]) { [weak self] in self?.ask.toggle() })") }
                // Asked from another app: Coldfall must not come forward for it.
                if n == 6 { NSApp.hide(nil) }
                if n == 8 { self.ask.open() }
                if n == 12 { self.ask.test(q) }
                if n == 48 { self.ask.test("and again") }
                if n == 76 { self.ask.close() }
                let now = "\(self.ask.state), yeti \(self.drip.view.mood) listening \(self.drip.view.listening), front app \(NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() ? "Coldfall" : "another"), hidden \(NSApp.isHidden)"
                if now != last { last = now; print("[\(Double(n) / 4)s] \(now)"); fflush(stdout) }
                if n == 88 { self.ask.end(); print("still here after closing it hidden: \(self.ask.state)"); exit(0) }
            }
        }
        // `--keep-selftest <desk>`: that desk's rule to keep, answered "keep it for this desk".
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--keep-selftest"), g + 1 < CommandLine.arguments.count {
            let desk = CommandLine.arguments[g + 1]
            var n = 0, at = 0
            Timer.inEveryMode(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self else { return }
                n += 1
                if n == 2 { self.openRemotely(desk, show: false) }
                if n > 120 { print("keep: gave up"); exit(1) }
                if at == 0, n > 10, let q = Decision.all().first(where: { $0.desk == desk && $0.keep != nil }) { at = n; self.decide(q.id, .pick(0)) }
                guard at > 0, n == at + 12 else { return }
                print("keep: card gone \(!Decision.all().contains { $0.keep != nil })\nkeep: told: " + (self.sessions[desk]?.screenText(lines: 6) ?? "").replacingOccurrences(of: "\n", with: ""))
                exit(0)
            }
        }
        // `--decide-selftest <desk>`: the presses on that desk's decisions
        // (coldfall-cli decide, asked from outside), printing each step.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--decide-selftest"), g + 1 < CommandLine.arguments.count {
            decideSelfTest(CommandLine.arguments[g + 1])
        }
        // `--drip-selftest a,b`: start those desks, point at Drip without
        // moving the real pointer, answer the first question on its card,
        // move away, and print each step. For a throwaway home with stand-in
        // agents, on a Mac with a notch; it quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--drip-selftest"), g + 1 < CommandLine.arguments.count {
            dripSelfTest(CommandLine.arguments[g + 1].split(separator: ",").map(String.init))
        }
        // `--grid-selftest a,b,c`: once a desk is up, put those beside it and
        // walk the grid (go to one, replace one, change places, take one
        // off), printing what is on screen after each step. For a throwaway
        // home; it quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--grid-selftest"), g + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[g + 1].split(separator: ",").map(String.init)
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                // The launch screen waits on Start: press it.
                guard self.visible?.started == true else { if tries == 2 { self.startWaiting() }; return }
                t.invalidate()
                self.gridSelfTest(names)
            }
        }
    }

    func dripSelfTest(_ names: [String]) {
        var tick = 0, last = ""
        var at = NSPoint(x: 5, y: 5)
        drip.pointer = { at }
        func say(_ s: String) { print("[\(Double(tick) / 4)s] \(s)"); fflush(stdout) }
        Timer.inEveryMode(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            tick += 1
            if tick == 8 { for n in names { self.openRemotely(n, show: false) } }
            if tick == 28 {
                guard let h = self.drip.home else { say("no notch on this Mac"); exit(2) }
                at = h; self.drip.view.onHover?(); say("pointing at him, mood \(self.companion.mood)")
            }
            let now = self.drip.cardTiles.map { "\($0.card.title) [\($0.card.label)] \($0.card.what.replacingOccurrences(of: "\n", with: " / ")) \($0.answers.count) answers" }.joined(separator: "; ")
            if now != last { last = now; say(now.isEmpty ? "cards shut" : "cards: \(now); \(self.drip.cardsFrame.map { "\(Int($0.width))x\(Int($0.height))" } ?? "")") }
            if tick == 36, let c = self.drip.cardsFrame { at = NSPoint(x: c.midX, y: c.midY); say("onto the cards") }
            if tick == 44 {
                guard let t = self.drip.cardTiles.first(where: { !$0.answers.isEmpty }) else { say("nothing to answer"); exit(1) }
                say("pressing \(t.card.options[0].label) on \(t.card.title): \(t.answers[0].accessibilityPerformPress())")
                say("pressing it again: \(t.answers[0].accessibilityPerformPress())")
            }
            if tick == 56 {
                for n in names { say("\(n) shows: " + (self.sessions[n]?.screenText(lines: 3) ?? "").replacingOccurrences(of: "\n", with: " / ")) }
                at = NSPoint(x: 5, y: 5); say("moving away")
            }
            if tick == 64 { say("open \(self.drip.cardsFrame != nil), Coldfall in front \(NSApp.isActive)"); exit(0) }
        }
    }

    func wrapSelfTest(_ names: [String]) {
        var tick = 0, last: [String: String] = [:], reopened = 0
        func say(_ s: String) { print("[\(tick)s] \(s)"); fflush(stdout) }
        Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            tick += 1
            if tick == 2 { for n in names { self.openRemotely(n, show: false) } }
            if tick == 6 {
                for n in names { if let s = self.sessions[n] { self.wrapUp(s.desk, s) } }
                say("sent; on screen: \(self.visible?.desk.name ?? "none")")
            }
            // As if you went on typing to a desk called "carry".
            if tick == 9 { self.sessions["carry"]?.typeOnBehalf(RemoteOpen.keystrokes("one more thing")) }
            guard tick > 6 else { return }
            for n in names {
                let row = self.sidebar.status[n]?.detail ?? "-"
                let now = "running \(self.sessions[n]?.started == true), wrapping \(self.wraps[n] != nil), row \(row), next \(self.ui.wrapNext[n] ?? "-"), notice \(Notice.all().first { $0.desk == n }?.text ?? "-")"
                if last[n] != now { last[n] = now; say("\(n): \(now)") }
            }
            if let w = NSApp.modalWindow, reopened > 0 {
                func buttons(_ v: NSView) -> [NSButton] { (v as? NSButton).map { [$0] } ?? v.subviews.flatMap(buttons) }
                func words(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(words) }
                say("asked: " + words(w.contentView!).joined(separator: " | ").prefix(330).replacingOccurrences(of: "\n", with: " "))
                buttons(w.contentView!).first { $0.title == "Start Fresh" }?.performClick(nil)
            }
            if self.wraps.isEmpty, reopened == 0, let i = self.deskIndex(names[0]) {
                reopened = tick
                DispatchQueue.main.async { self.show(i); if self.visible?.started != true { self.startWaiting() } }
            }
            // Stopping a desk takes its "stayed open" down; a reminder outlives
            // the stop and goes when dismissed.
            if reopened > 0, tick == reopened + 9, let s = self.sessions["stay"] {
                self.endDesk(s.desk)
                say("stopped stay: notice \(Notice.all().first { $0.desk == "stay" }?.text ?? "-")")
                Notice.add(desk: names[0], text: "buy milk")
                if let g = self.sessions[names[0]] {
                    let d = g.desk; self.endDesk(d)
                    let need = { self.feedItems().first { $0.desk == d.name } }
                    say("stopped \(d.name): card \(need().map { "\($0.reason ?? "") / \($0.tail)" } ?? "-")")
                    self.activity.onDismiss?(.init(desk: d.name, what: "buy milk", options: [], since: nil, kind: .reminder))
                    say("dismissed: card \(need()?.tail ?? "-")")
                }
                exit(0)
            }
            if reopened > 0, tick == reopened + 12 {
                say("\(names[0]) now shows: " + (self.sessions[names[0]]?.screenText(lines: 6) ?? "not running").replacingOccurrences(of: "\n", with: " / "))
                exit(0)
            }
            if tick > 170 { say("gave up"); exit(1) }
        }
    }

    func gridSelfTest(_ names: [String]) {
        func say(_ what: String) {
            let on = slots.map { $0.session?.desk.name ?? "-" }
            let sizes = slots.map { "\(Int($0.view.frame.width))x\(Int($0.view.frame.height))" }
            let running = Set(sessions.filter { $0.value.started }.map(\.key))
            let row = DeskTabs.list(desks, current: visible?.desk.name, running: running, onScreen: onScreen.map(\.desk.name))
            let seen = onScreen.filter(\.isVisible).map(\.desk.name)
            print("grid: \(what): on screen \(on) keys \(visible?.desk.name ?? "-") tabs \(row) seen \(seen) title \(window.title) cells \(sizes)")
            fflush(stdout)
        }
        var steps: [(String, () -> Void)] = []
        say("start")
        for n in names { steps.append(("open \(n) beside", { [self] in if let i = deskIndex(n) { openBeside(i) } })) }
        if let first = slots.first?.session?.desk.name {
            steps.append(("choose \(first), already on screen", { [self] in if let i = deskIndex(first) { show(i) } }))
        }
        if let spare = desks.first(where: { d in !names.contains(d.name) && d.name != visible?.desk.name && !d.hidden }) {
            steps.append(("choose \(spare.name), not on screen", { [self] in if let i = deskIndex(spare.name) { show(i) } }))
        }
        steps.append(("drag the first onto the last", { [self] in
            guard let s = slots.first?.session, let last = slots.last else { return }
            let pt = last.view.convert(NSPoint(x: last.view.bounds.midX, y: last.view.bounds.midY), to: nil)
            headerDragged(s, to: pt, dropped: false)
            headerDragged(s, to: pt, dropped: true)
        }))
        // The menu bar is rebuilt whenever desks or keys change; twice here,
        // because a menu kept between builds raised on the second (0.3.43).
        steps.append(("rebuild the menu bar twice", { [self] in installMenu(); installMenu() }))
        // Every tab has its desk's right-click menu, also for a desk from a
        // group the list isn't showing.
        steps.append(("tab menus", { [self] in
            for s in onScreen {
                let titles = tabMenu(s.desk.name)?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? []
                print("grid: tab menu for \(s.desk.name): \(titles.count) items: \(titles.prefix(6))")
            }
        }))
        // Clicking a group is a look at its desks: the list changes, the
        // desks on screen do not.
        steps.append(("look at another group", { [self] in
            guard let other = desks.first(where: { $0.group != visible?.desk.group && !$0.hidden }) else { return }
            print("grid: the list showed \(sidebar.shownOrder)")
            sidebar.browse(other.group)
            print("grid: looking at \(other.group ?? "General"), the list shows \(sidebar.shownOrder)")
        }))
        steps.append(("show only the one with the keys", { [self] in showOnlyThis(nil) }))
        steps.append(("show all side by side, from the last tab", { [self] in
            let m = tabMenu(tabRow.last ?? "")
            print("grid: the last tab's menu starts \(m?.items.prefix(3).map { $0.isSeparatorItem ? "-" : $0.title } ?? [])")
            if let it = m?.items.first(where: { $0.action == #selector(showAllBeside(_:)) }) { showAllBeside(it) }
        }))
        steps.append(("take the one with the keys off", { [self] in closeBeside() }))
        steps.append(("take the first off", { [self] in closeSlot(0) }))
        var i = 0
        Timer.inEveryMode(withTimeInterval: 1.2, repeats: true) { t in
            guard i < steps.count else { t.invalidate(); print("grid: done"); fflush(stdout); exit(0) }
            steps[i].1(); say(steps[i].0); i += 1
        }
    }

    func tabsSelfTest() {
        func say(_ what: String) {
            let l = ui.tabLayout
            let row = l.arrange(tabRowNames(), current: visible?.desk.name).map { item -> String in
                switch item {
                case .tab(let n, let g): return g.map { "\(n)(\(l.groups[$0].name))" } ?? n
                case .label(let g, let hidden): return "[\(l.groups[g].name)\(hidden > 0 ? " +\(hidden)" : "")]"
                }
            }
            print("tabs: \(what): \(row.joined(separator: " ")) drawn \(tabs.drawnRow)")
            fflush(stdout)
        }
        ui.tabLayout = TabLayout()
        refreshTabs(sidebar.status)
        say("start")
        var steps: [(String, () -> Void)] = []
        steps.append(("drag the last tab to the front", { [self] in
            guard let last = tabRow.last, let first = tabRow.first else { return }
            tabs.dragForTest(last, before: first)
        }))
        steps.append(("group the first tab", { [self] in
            guard let first = tabRow.first else { return }
            changeTabs { $0.newGroup(named: "Classes", with: first) }
        }))
        steps.append(("add the last tab to the group from its menu", { [self] in
            guard let last = tabRow.last else { return }
            changeTabs { $0.add(last, to: 0, shown: self.tabRow) }
        }))
        steps.append(("drag the ungrouped tab between the group's two", { [self] in
            guard tabRow.count >= 3 else { return }
            tabs.dragForTest(tabRow[2], before: tabRow[1])
        }))
        steps.append(("drag that tab past the end, out of the group", { [self] in
            guard tabRow.count >= 3 else { return }
            tabs.dragForTest(tabRow[1], before: nil)
        }))
        steps.append(("fold the group", { [self] in changeTabs { $0.toggle(0) } }))
        steps.append(("unfold it and drop a tab where it already stands", { [self] in
            changeTabs { $0.toggle(0) }
            guard tabRow.count >= 2 else { return }
            tabs.dragForTest(tabRow[0], before: tabRow[1])
        }))
        steps.append(("drag the outside tab onto the group's front", { [self] in
            guard let last = tabRow.last, let first = tabRow.first else { return }
            tabs.dragForTest(last, before: first)
        }))
        var i = 0
        Timer.inEveryMode(withTimeInterval: 0.8, repeats: true) { t in
            guard i < steps.count else { t.invalidate(); print("tabs: done"); fflush(stdout); exit(0) }
            steps[i].1(); say(steps[i].0); i += 1
        }
    }

    /// Undo one answer, confirm another, then press a card whose question has
    /// been replaced. For a throwaway home with a stand-in agent; it quits when done.
    func decideSelfTest(_ desk: String) {
        var n = 0, step = 0, old: String?, wait = 0
        func say(_ s: String) { print("decide: \(s)"); fflush(stdout) }
        func got() -> Int { (sessions[desk]?.screenText(lines: 60) ?? "").replacingOccurrences(of: "\n", with: "").components(separatedBy: "My answer to").count - 1 }
        Timer.inEveryMode(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            n += 1
            if n == 2 { self.openRemotely(desk, show: false) }
            if n > 160 { say("gave up at step \(step)"); exit(1) }
            guard n > 10, n >= wait, let q = Decision.all().first(where: { $0.desk == desk }) ?? (step == 5 || step == 6 || step == 9 ? .init(id: "", desk: desk, question: "", options: []) : nil) else { return }
            switch step {
            case 0: say("asked: \(q.question) \(q.options.map(\.label))"); self.decide(q.id, .pick(1)); say("picked, \(String(describing: self.decisionState[q.id]))"); wait = n + 2
            case 1: self.decide(q.id, .back); say("undone, \(String(describing: self.decisionState[q.id]))"); wait = n + 10
            case 2: say("told the desk \(got()) times after undo"); self.decide(q.id, .confirm); say("a confirm nobody was shown: \(String(describing: self.decisionState[q.id]))"); wait = n + 1
            case 3: self.decide(q.id, .pick(0)); say("picked the one that sends, \(String(describing: self.decisionState[q.id]))"); wait = n + 10
            case 4: say("told the desk \(got()) times before confirming"); self.decide(q.id, .confirm); say("confirmed, \(String(describing: self.decisionState[q.id]))"); wait = n + 11
            case 5: say("told the desk \(got()) times")
            case 6: say("card gone: \(q.id.isEmpty)"); say("on its screen: " + (self.sessions[desk]?.screenText(lines: 8) ?? "").replacingOccurrences(of: "\n", with: " ")); say("ready for another")
            case 7: guard q.id != old else { return }; old = q.id; self.decide(q.id, .pick(1)); say("picked in the second"); say("replace it now"); wait = n + 11
            case 8: say("asked instead: \(q.question); told the desk \(got()) times; its state \(String(describing: self.decisionState[q.id]))"); self.decide(old ?? "", .pick(0)); say("a press on the old card: \(self.decisionState.isEmpty ? "nothing" : "something")"); self.decide(q.id, .dismiss)
            default: say("dismissed, \(Decision.all().count) up"); exit(0)
            }
            step += 1
        }
    }
}
