import AppKit
import ColdfallCore

/// Claude sourcing in the app (see Sourcing in the core): the cards in
/// Needs You, taking a task, sending it back, posting one.
extension Controller {
    /// Where taken tasks' copies go.
    static var sourcingRoot: String { NSString(string: "~/Code/claude-sourcing").expandingTildeInPath }

    /// One pass over followed and owned repositories, in the background,
    /// never two at once, at most every ten minutes. Only your own `gh`.
    func checkSourcing(force: Bool = false) {
        guard !sourcingBusy, force || Date().timeIntervalSince(sourcingLast) >= Sourcing.every else { return }
        let c = Sourcing.load()
        sidebar.sourcingDesks = Set(c.taken.map(\.desk))
        guard c.active, let gh = DeskConfig.which("gh") else { sourcingTasks = []; sourcingProposals = []; return }
        sourcingLast = Date()
        sourcingBusy = true
        let known = sourcingMe
        DispatchQueue.global(qos: .utility).async {
            let run: Sourcing.Runner = { e, a, cwd in Sourcing.run(e, a, cwd: cwd, timeout: 30) }
            let me = known ?? Sourcing.me(gh: gh, runner: run)
            var tasks: [Sourcing.Task] = [], props: [Sourcing.Proposal] = []
            for r in c.follow where Sourcing.validRepo(r) {
                let out = run(gh, Sourcing.listTasks(r), nil)
                if out.ok { tasks += Sourcing.tasks(json: out.out, repo: r) }
            }
            for r in c.projects.keys.sorted() where Sourcing.validRepo(r) {
                let out = run(gh, Sourcing.listProposals(r), nil)
                if out.ok { props += Sourcing.proposals(json: out.out, repo: r) }
            }
            DispatchQueue.main.async {
                self.sourcingBusy = false
                self.sourcingMe = me
                let before = Set(self.sourcingCardKeys)
                self.sourcingTasks = tasks
                self.sourcingProposals = props
                // Set-asides for things no longer open are dropped.
                var c2 = Sourcing.load()
                let kept = Sourcing.prune(c2.dismissed, live: tasks.map(\.key) + props.map(\.key))
                if kept != c2.dismissed { c2.dismissed = kept; Sourcing.save(c2) }
                // A banner for each card that is new since the last look.
                for (k, title, body) in self.sourcingBanners() where !before.contains(k) && self.ui.notifyDesks {
                    self.notifier.notice(id: "sourcing." + k, title: title, body: body)
                }
                self.feed.refresh(force: true)
            }
        }
    }

    private var sourcingShownTasks: [Sourcing.Task] {
        let c = Sourcing.load()
        return Sourcing.open(sourcingTasks, me: sourcingMe ?? "", dismissed: Set(c.dismissed), taken: c.taken)
    }
    private var sourcingShownProposals: [Sourcing.Proposal] {
        Sourcing.waiting(sourcingProposals, dismissed: Set(Sourcing.load().dismissed))
    }
    var sourcingCardKeys: [String] { sourcingShownTasks.map(\.key) + sourcingShownProposals.map(\.key) }

    private func sourcingBanners() -> [(String, String, String)] {
        sourcingShownTasks.map { ($0.key, "A task to take on: \($0.repo)", $0.title) }
            + sourcingShownProposals.map { ($0.key, "A proposal for \($0.repo) from \($0.author)", $0.title) }
    }

    /// The cards for Needs You.
    func sourcingCards() -> [FeedPanel.Item] {
        let c = Sourcing.load()
        let tasks = sourcingShownTasks.map { t -> FeedPanel.Item in
            let body = t.body.trimmingCharacters(in: .whitespacesAndNewlines)
            return FeedPanel.Item(desk: t.repo, runtime: "claude", icon: nil,
                                  reason: "has a task for your Claude: #\(t.number)",
                                  prompt: nil, tail: t.title + (body.isEmpty ? "" : "\n\n" + String(body.prefix(600))),
                                  unread: "", sourcing: .init(key: t.key, buttons: ["Take It…", "Open Task", "Not for Me"]))
        }
        let props = sourcingShownProposals.map { p -> FeedPanel.Item in
            let desk = c.projects[p.repo] ?? p.repo
            let d = desks.first { $0.name == desk }
            return FeedPanel.Item(desk: desk, runtime: d?.runtime ?? "claude", icon: d?.icon,
                                  reason: "has a proposal from \(p.author)" + (p.task.map { " for task #\($0)" } ?? ""),
                                  prompt: nil, tail: p.title + "\n\nPull request #\(p.number) in \(p.repo). It lands only if you merge it.",
                                  unread: "", sourcing: .init(key: p.key, buttons: ["Open Proposal", "Merge…", "Not Now"]))
        }
        return tasks + props
    }

    /// A card's button. Nil when done (the card goes or changes), else a line to show.
    func sourcingChoice(_ key: String, _ n: Int) -> String? {
        if let t = sourcingTasks.first(where: { $0.key == key }) {
            switch n {
            case 0: return takeTask(t)
            case 1: openGitHub(t.url); return "Opened in your browser."
            default: dismissSourcing(key); return nil
            }
        }
        if let p = sourcingProposals.first(where: { $0.key == key }) {
            switch n {
            case 0: openGitHub(p.url); return "Opened in your browser."
            case 1: return mergeProposal(p)
            default: dismissSourcing(key); return nil
            }
        }
        return "That's no longer open."
    }

    private func openGitHub(_ s: String) {
        if let u = URL(string: s), u.scheme == "https", u.host == "github.com" { NSWorkspace.shared.open(u) }
    }

    private func dismissSourcing(_ key: String) {
        var c = Sourcing.load()
        if !c.dismissed.contains(key) { c.dismissed.append(key); Sourcing.save(c) }
    }

    // MARK: - taking a task

    /// Asks first, saying what will be posted and where things go.
    func takeTask(_ t: Sourcing.Task) -> String? {
        guard let gh = DeskConfig.which("gh") else { return "Claude sourcing needs GitHub's gh, signed in." }
        let folder = Sourcing.folder(t, root: Self.sourcingRoot)
        let a = NSAlert()
        a.messageText = "Take task #\(t.number) from \(t.repo)?"
        a.informativeText = "“\(t.title)”\n\nColdfall will:\n"
            + "• say on the issue, as you on GitHub, that you're taking it\n"
            + "• copy the project to \((folder as NSString).abbreviatingWithTildeInPath) (forking it to your GitHub first if you can't push to it)\n"
            + "• open a Claude desk there with the task typed in. Nothing is sent until you press Return.\n\n"
            + "When it's done, right-click the desk and choose Send Back as Proposal."
        a.addButton(withTitle: "Take It"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let names = Set(desks.map { $0.name.lowercased() })
        DispatchQueue.global(qos: .userInitiated).async {
            let run: Sourcing.Runner = { e, a, cwd in Sourcing.run(e, a, cwd: cwd, timeout: 300) }
            let r = Sourcing.take(t, root: Self.sourcingRoot, desks: names, gh: gh, git: "/usr/bin/git", runner: run)
            DispatchQueue.main.async { self.tookTask(t, r.taken, r.problem) }
        }
        return "Taking it: copying \(t.repo)…"
    }

    private func tookTask(_ t: Sourcing.Task, _ taken: Sourcing.Taken?, _ problem: String?) {
        guard let k = taken else {
            let e = NSAlert(); e.messageText = "Couldn't take task #\(t.number)"; e.informativeText = problem ?? ""; e.runModal()
            return
        }
        var c = Sourcing.load()
        c.taken.append(k)
        Sourcing.save(c)
        sidebar.sourcingDesks = Set(c.taken.map(\.desk))
        var d = Desk(name: k.desk, runtime: "claude", cwd: k.folder)
        d.declaredRuntime = true
        d.group = "Claude sourcing"
        desks.append(d)
        guard persist() else { return }
        desks = DeskOrder.grouped(desks)
        refreshRail(); installMenu()
        feed.refresh(force: true)
        guard let i = deskIndex(k.desk) else { return }
        show(i)
        typeWhenReady(desk: k.desk, Sourcing.prompt(t, branch: k.branch), tries: 30)
    }

    /// Type into a desk once its agent is running and has gone quiet,
    /// without pressing Return: the person reads it and sends it. Never into
    /// a bare shell (an agent that didn't start): then it goes on the
    /// clipboard, with a notice saying so.
    func typeWhenReady(desk: String, _ text: String, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, let s = self.sessions[desk] else { return }
            let quiet = s.lastOutput.map { Date().timeIntervalSince($0) >= 3 } ?? false
            if s.started, quiet, s.agentAlive() { s.typeOnBehalf(Array(text.utf8)); return }
            if tries > 0 { self.typeWhenReady(desk: desk, text, tries: tries - 1); return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self.notifier.notice(id: "sourcing.typed." + desk, title: "\(desk): the task is on the clipboard",
                                 body: "Its agent didn't start in time to type it in. Paste it once it's running.")
        }
    }

    // MARK: - sending it back

    func sendBackTask(desk: String) {
        guard let gh = DeskConfig.which("gh") else { NSSound.beep(); return }
        guard let k = Sourcing.load().taken.first(where: { $0.desk == desk }) else { return }
        let run: Sourcing.Runner = { e, a, cwd in Sourcing.run(e, a, cwd: cwd, timeout: 30) }
        let p = Sourcing.pending(k, git: "/usr/bin/git", runner: run)
        guard !p.commits.isEmpty || p.uncommitted else {
            let e = NSAlert(); e.messageText = "Nothing to send yet"
            e.informativeText = "\(desk) has no commits and no changes on \(k.branch). Ask it to do the task and commit."
            e.runModal(); return
        }
        let a = NSAlert()
        a.messageText = "Send task #\(k.number) back to \(k.repo)?"
        var info = "Coldfall will push \(k.branch) to " + (k.remote == "fork" ? "your fork" : k.repo)
            + " and open a pull request on \(k.repo), marked Claude-sourced, for the owner to review.\n"
        if !p.commits.isEmpty { info += "\nCommits:\n" + p.commits.prefix(8).map { "• " + $0 }.joined(separator: "\n") }
        if p.uncommitted { info += "\n\nChanges not yet committed will be committed first, as “Task #\(k.number): \(k.title)”." }
        info += "\n\nA note for the owner (optional):"
        a.informativeText = info
        let note = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 60))
        note.placeholderString = "What changed, anything to check"
        a.accessoryView = note
        a.addButton(withTitle: "Send Back"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let text = note.stringValue
        let known = sourcingMe
        DispatchQueue.global(qos: .userInitiated).async {
            let run: Sourcing.Runner = { e, a, cwd in Sourcing.run(e, a, cwd: cwd, timeout: 300) }
            guard let me = known ?? Sourcing.me(gh: gh, runner: run) else {
                DispatchQueue.main.async { let e = NSAlert(); e.messageText = "gh isn't signed in"; e.runModal() }
                return
            }
            let r = Sourcing.sendBack(k, note: text, me: me, gh: gh, git: "/usr/bin/git", runner: run)
            DispatchQueue.main.async {
                let e = NSAlert()
                if let why = r.problem {
                    e.messageText = "Couldn't send it back"; e.informativeText = why
                } else {
                    var c = Sourcing.load()
                    if let j = c.taken.firstIndex(where: { $0.key == k.key }) { c.taken[j].sent = r.url ?? "sent"; Sourcing.save(c) }
                    e.messageText = "Sent back to \(k.repo)"
                    e.informativeText = "The owner gets it to review." + (r.url.map { "\n\n" + $0 } ?? "")
                    if let u = r.url { e.addButton(withTitle: "OK"); e.addButton(withTitle: "Open Pull Request")
                        if e.runModal() == .alertSecondButtonReturn { self.openGitHub(u) }
                        return
                    }
                }
                e.runModal()
            }
        }
    }

    // MARK: - posting a task, merging a proposal

    func postTask(desk: String) {
        guard let gh = DeskConfig.which("gh"), let d = desks.first(where: { $0.name == desk }) else { NSSound.beep(); return }
        let remote = Sourcing.run("/usr/bin/git", ["remote", "get-url", "origin"], cwd: d.resolvedCwd, timeout: 10)
        guard remote.ok, let repo = Sourcing.repo(fromRemote: remote.out) else {
            let e = NSAlert(); e.messageText = "\(desk)'s folder isn't a GitHub project"
            e.informativeText = "Claude sourcing posts tasks as issues on the project's GitHub repository. "
                + "\((d.resolvedCwd as NSString).abbreviatingWithTildeInPath) has no GitHub remote called origin."
            e.runModal(); return
        }
        let a = NSAlert()
        a.messageText = "Post a task to \(repo)"
        a.informativeText = "It goes up as a public issue on GitHub labelled claude-sourcing, for anyone following the project to take on with their own Claude. "
            + "Their work comes back as a pull request; nothing lands unless you merge it."
        let title = NSTextField(frame: NSRect(x: 0, y: 64, width: 420, height: 24))
        title.placeholderString = "Title: Add tests for the parser"
        let body = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 58))
        body.placeholderString = "What to do, and how to know it's done"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 90))
        box.addSubview(title); box.addSubview(body)
        a.accessoryView = box
        a.addButton(withTitle: "Post Task"); a.addButton(withTitle: "Cancel")
        // Laid out (buttons and all) first, or the alert gives the keys to its first button.
        a.layout()
        a.window.initialFirstResponder = title
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let t = title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { NSSound.beep(); return }
        let b = body.stringValue
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Sourcing.run(gh, Sourcing.makeLabel(repo), timeout: 30)
            let r = Sourcing.run(gh, Sourcing.post(repo, title: t, body: b), timeout: 60)
            DispatchQueue.main.async {
                let e = NSAlert()
                if r.ok {
                    var c = Sourcing.load(); c.projects[repo] = desk; Sourcing.save(c)
                    e.messageText = "Posted to \(repo)"
                    e.informativeText = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
                        + "\n\nProposals for it will come to Needs You."
                    self.checkSourcing(force: true)
                } else {
                    e.messageText = "Couldn't post it"; e.informativeText = r.err
                }
                e.runModal()
            }
        }
    }

    private func mergeProposal(_ p: Sourcing.Proposal) -> String? {
        guard let gh = DeskConfig.which("gh") else { return "Needs GitHub's gh." }
        let a = NSAlert()
        a.messageText = "Merge “\(p.title)” into \(p.repo)?"
        a.informativeText = "Pull request #\(p.number) from \(p.author). It's squashed into one commit on the project's main branch. "
            + "Look it over first (Open Proposal) if you haven't."
        a.addButton(withTitle: "Merge"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let r = Sourcing.run(gh, Sourcing.merge(p), timeout: 60)
        guard r.ok else { return "Couldn't merge: " + (r.err.split(separator: "\n").first.map(String.init) ?? "") }
        sourcingProposals.removeAll { $0.key == p.key }
        return nil
    }

    // MARK: - following a project

    @objc func followForSourcing() {
        var c = Sourcing.load()
        let a = NSAlert()
        a.messageText = "Claude sourcing: follow a project"
        a.informativeText = "Its open tasks come to Needs You, to take on with your own Claude. "
            + "Name it as owner/repository on GitHub. Leave it empty and press Follow to see what you follow."
            + (c.follow.isEmpty ? "" : "\n\nFollowing: " + c.follow.joined(separator: ", ") + "\nType one of those to stop following it.")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        f.placeholderString = "owner/repository"
        a.accessoryView = f
        a.addButton(withTitle: "Follow"); a.addButton(withTitle: "Cancel")
        // Laid out (buttons and all) first, or the alert gives the keys to its first button.
        a.layout()
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let r = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty else { return }
        guard Sourcing.validRepo(r) else { NSSound.beep(); return }
        let following: Bool
        if let i = c.follow.firstIndex(where: { $0.lowercased() == r.lowercased() }) { c.follow.remove(at: i); following = false }
        else { c.follow.append(r); following = true }
        Sourcing.save(c)
        checkSourcing(force: true)
        guard following, let gh = DeskConfig.which("gh") else { return }
        // Coldfall only checks while it runs; GitHub tells you the rest of the time.
        let w = NSAlert()
        w.messageText = "Also watch \(r) on GitHub?"
        w.informativeText = "Coldfall shows its tasks while it's running. Watching the project on GitHub means a new task also "
            + "reaches you by GitHub's email and phone app when Coldfall is closed. It changes your GitHub notification "
            + "settings for this project only; you can unwatch it on GitHub any time."
        w.addButton(withTitle: "Watch on GitHub"); w.addButton(withTitle: "Not Now")
        guard w.runModal() == .alertFirstButtonReturn else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let res = Sourcing.run(gh, Sourcing.watch(r), timeout: 30)
            DispatchQueue.main.async {
                guard !res.ok else { return }
                let e = NSAlert(); e.messageText = "Couldn't watch \(r) on GitHub"
                e.informativeText = res.err.split(separator: "\n").first.map(String.init) ?? ""
                e.runModal()
            }
        }
    }
}
