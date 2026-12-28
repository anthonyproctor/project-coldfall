// Coldfall M1 — the desk switcher.
//
// The agent is the unit of work. Each desk owns a long-lived terminal running
// the vendor's own CLI; switching desks swaps which one is visible without
// touching the process. Close the window, the desk keeps running.

import AppKit
import SwiftTerm
import ColdfallCore

// MARK: - app

final class Controller: NSObject, NSApplicationDelegate, LocalProcessTerminalViewDelegate, NSSplitViewDelegate, NSWindowDelegate, NSMenuDelegate {
    var window: NSWindow!
    let sidebar = SidebarView()
    let tree = FileTreeView()
    /// Where the desk that has the keys is drawn: its cell of the grid.
    var host: NSView { slots[keySlot].view }
    let reader = ReaderView()
    let split = SoftSplitView()
    let meter = MeterBar()
    let watcher = WorkspaceWatcher()
    var desks: [Desk] = []
    var sessions: [String: DeskSession] = [:]
    var visible: DeskSession?
    var ui = UIState.load()
    let deskScroll = NSScrollView()
    let strip = TitleStrip()
    var rail: NSSplitView!
    /// The middle column: a header naming the desk, and the terminal under it.
    let center = NSView()
    let tabs = TabBar()
    /// The reader's home when it is docked beside the terminal (the default).
    let readerPane = NSView()
    /// Collapses the meter to nothing when it is toggled off.
    var meterZero: NSLayoutConstraint!
    let palette = Palette()
    let updates = Updates()
    var promptHelper: PromptHelper?

    /// Held for the app's life: no App Nap. macOS slows the timers of an app
    /// that is in the background, and Coldfall's are the point of it (status
    /// for coldfall-cli, desks noticed waiting, schedules). Measured: status
    /// went 16 seconds between writes on an idle Mac, past what coldfall-cli
    /// allows. The Mac can still sleep.
    var noNap: NSObjectProtocol?

    /// The phone's chat view (see Chat): each desk's transcript, when it was
    /// last looked for, and the reader that follows them.
    var chatSources: [String: (path: String?, at: Date)] = [:]
    var chatFinding = Set<String>()
    var chatJobs = Set<String>()
    var chatDone: [String: Chat.View?] = [:]
    let chatTail = Chat.Tail()

    /// For Shortcuts and Siri (see Intents.swift), which run inside the app.
    static weak var shared: Controller?

    /// Your shortcuts from keys.json over the built-in ones (see KeyMap).
    /// Problems in the file are kept for Settings to show.
    var keyMapProblems: [String] = []
    var keyMapStamp: Date?

    // MARK: - schedules

    let schedules = SchedulesPanel()
    /// The due time each schedule was last dealt with, from the run log.
    lazy var scheduleHandled: [String: Date] = {
        var m: [String: Date] = [:]
        for r in Schedule.runs() { m[r.name] = max(m[r.name] ?? .distantPast, Date(timeIntervalSince1970: r.at)) }
        return m
    }()
    let schedulesSince = Date()

    // MARK: - conversations

    let transcripts = TranscriptsPanel()

    // MARK: - back, forward, reopen

    var history = VisitHistory()
    var closedDesks = ClosedDesks()
    /// Going back or forward mustn't itself count as a new visit.
    var steppingHistory = false

    /// A desk saving its notes before it stops (WrapUp).
    struct Wrapping {
        let session: DeskSession, code: String, sent: Date
        var reply: WrapUp.Reply?
        var replyAt = Date()
        var carriedOn = false
    }
    var wraps: [String: Wrapping] = [:]

    /// Desks that asked to close themselves, until their reply is finished.
    var closeAsked: [String: (session: DeskSession, at: Date)] = [:]
    var wrapTimer: Timer?
    var wrapReading = false
    let wrapTail = Chat.Tail()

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

    /// The last week's report, for budgets on desks and the Start screen.
    var lastReport: Usage.Report?

    /// The desk shown at launch, or stopped, and not yet started. By name,
    /// not index: the list moves under it.
    var waitingName: String?
    /// Desks that were running when Coldfall last closed and aren't back.
    var restoreOffer: [String] = []
    var stoppedNote: NSView?

    // MARK: - keep active groups on top

    /// When each desk was last opened, for "most recently used".
    var lastVisited: [String: Date] = [:]
    var liveTimer: Timer?
    var lastLiveApply = Date.distantPast

    // MARK: - opening desks from outside (coldfall-cli open)

    var lastRemoteServe = Date.distantPast
    var lastRemoteStatus = Date.distantPast

    // MARK: - agents installed after the first run

    var offerTimer: Timer?

    var inventoryWindow: InventoryWindow?
    /// Desks whose servers, hooks, skills or plugins changed since they were
    /// last looked at: name -> how many. Shown on the desk's row.
    var inventoryNews: [String: Int] = [:]

    /// The changelog lives in the repo, so the app and GitHub read one file.
    /// What Coldfall would leave behind, and an offer to remove it. Nothing
    /// here touches the agents: that is the first thing the alert says.
    @objc func openUninstall() {
        let items = Uninstall.items()
        let recorders = Uninstall.settingsFiles(desks: desks).filter { Limits.recorderInstalledAt($0) }

        let a = NSAlert()
        a.messageText = "Remove Project Coldfall's files?"
        let body = Uninstall.summary(items: items, recorders: recorders, doneHook: DoneSignal.isInstalled)
        a.informativeText = body
        if items.isEmpty && recorders.isEmpty {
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

    @objc func refreshTree() { tree.refresh() }

    /// New File: named in the folder of the desk on screen (or a path inside
    /// it), made empty, and opened in the reader's editor.
    @objc func newFileInDesk() {
        let name = visible?.desk.name ?? waitingName
        guard let d = desks.first(where: { $0.name == name }), d.host == nil else { NSSound.beep(); return }
        let folder = d.resolvedCwd
        let a = NSAlert()
        a.messageText = "New file in \((folder as NSString).abbreviatingWithTildeInPath)"
        a.informativeText = "A name, or a path inside the folder (folder/name)."
        // A name from what the desks said lately: the one on screen first,
        // then the others that wrote most recently (a desk teaching you, say).
        var said: [String] = []
        if let v = visible { said.append(v.screenText(lines: 300)) }
        let others = sessions.values.filter { $0.started && $0 !== visible }
            .sorted { ($0.lastOutput ?? .distantPast) > ($1.lastOutput ?? .distantPast) }.prefix(4)
        said += others.map { $0.screenText(lines: 300) }
        let guess = ReaderEdit.suggestedName(from: said) {
            FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent($0))
        }
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        f.placeholderString = guess.map { "\($0)   (Tab to use it)" } ?? "a name, like main.py"
        let filler = TabFill(guess)
        f.delegate = filler
        a.accessoryView = f
        a.addButton(withTitle: "Create"); a.addButton(withTitle: "Cancel")
        // Laid out (buttons and all) first, or the alert gives the keys to its first button.
        a.layout()
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        _ = filler
        // Create with the box empty takes the suggestion.
        let typed = f.stringValue.trimmingCharacters(in: .whitespaces)
        let r = ReaderEdit.newFile(typed.isEmpty ? (guess ?? "") : typed, in: folder)
        guard let path = r.path else {
            let e = NSAlert(); e.messageText = "Couldn't make that file"; e.informativeText = r.problem ?? ""; e.runModal()
            return
        }
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        } catch {
            let e = NSAlert(); e.messageText = "Couldn't make that file"; e.informativeText = error.localizedDescription; e.runModal()
            return
        }
        tree.refresh()
        // Shown wherever the reader is (its pane or its own window), then edited.
        openReader(URL(fileURLWithPath: path))
        reader.openForEditing(URL(fileURLWithPath: path))
    }
    @objc func toggleHiddenFiles(_ item: NSMenuItem?) {
        ui.showHiddenFiles.toggle(); ui.save()
        FileNode.showHidden = ui.showHiddenFiles
        item?.state = ui.showHiddenFiles ? .on : .off
        tree.relistAll()
    }
    @objc func undoMove() { tree.undoLastMove() }

    // MARK: - NSSplitViewDelegate
    //
    // Floors on every pane. Without these the rail divider could be dragged —
    // or land, on a short window — such that the desk list had zero height and
    // no way back, which is exactly what happened with the tree on top.

    func splitView(_ sv: NSSplitView, constrainMinCoordinate p: CGFloat,
                   ofSubviewAt i: Int) -> CGFloat {
        if sv === rail { return p + 80 }
        // rail at least 170; the terminal at least 320.
        if sv === split { return p + (i == 0 ? 170 : 320) }
        return p + 120          // a pane, which needs far less room than the rail
    }

    func splitView(_ sv: NSSplitView, constrainMaxCoordinate p: CGFloat,
                   ofSubviewAt i: Int) -> CGFloat {
        if sv === rail { return p - 120 }
        // terminal at least 320; the reader at least 280.
        if sv === split { return p - (i == 0 ? 320 : 280) }
        return p - 120
    }

    func splitView(_ sv: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        // Only the terminal absorbs a window resize; the rail and the reader
        // keep the widths the user gave them. Panes inside a desk share.
        sv === split ? view === center : true
    }

    /// The cross-vendor bridge: drive the mailbox rather than invent a protocol.
    var updateWindow: UpdateWindow?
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

    var settings: SettingsWindow?
    var welcome: WelcomeWindow?

    @objc func openSettings() {
        settings = SettingsWindow(projectDir: visible?.desk.resolvedCwd
                                  ?? desks.first?.resolvedCwd
                                  ?? FileManager.default.currentDirectoryPath)
        settings?.onSaved = { [weak self] in self?.reloadDesks() }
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
    func reloadDesks() {
        var fresh = DeskOrder.grouped(DeskConfig.load())
        guard !fresh.isEmpty else { return }
        // A desk renamed on disk keeps its running terminal: its session,
        // and what the rail knows about it, move to the new name.
        var pinned = false
        for (from, to) in DeskSync.renames(from: desks, to: fresh) {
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

    /// desks.toml as this app last read or wrote it. Anything else on disk
    /// was written by someone else.
    var knownConfig: String?
    let configWatcher = DeskConfigWatcher(path: DeskConfig.path)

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

    var agentsPanel: AgentsPanel?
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
    var appearanceObserver: NSKeyValueObservation?

    /// Refresh the activity badges once a second.
    ///
    /// Polled rather than event-driven on purpose: "finished" is inferred from
    /// output STOPPING, and nothing fires an event when data does not arrive.
    /// A one-second tick against a handful of desks costs nothing.
    /// What desks' agents have said about being done (see DoneSignal).
    let doneSignals: DoneSignal.Reader = { DoneSignal.trim(); LogTrim.atLaunch(); return DoneSignal.Reader() }()

    /// Claude desks that say they need you: has the conversation gone on
    /// since (see MovedOn)? Checked every few seconds, only while one is
    /// asking, off the main thread. The conversation file is looked up once
    /// per question.
    var movedOnTimer: Timer?
    var movedOnBusy = false
    var movedOnPaths: [String: (at: Date, path: String)] = [:]
    var activityTimer: Timer?
    /// Each desk's state as of the last tick, to notice it change.
    var lastActivity: [String: DeskActivity] = [:]
    /// The same, as last announced (see MovedOn.hold).
    var lastTold: [String: DeskActivity] = [:]
    /// The agent's report each desk was last alerted for (see NotifyRule).
    var lastAlerted: [String: Date] = [:]
    /// Each desk's notice a phone was last told of, by its time (see Notice).
    var noticePhoned: [String: Double] = [:]
    let notifier = Notifier()
    var inboxServer: InboxServer?
    let phonePush = PhonePush()
    /// The report each desk's phone notice last went out for (see PhoneRule).
    var phoneAlerted: [String: Date] = [:]
    let peek = PeekPanel()
    let feed = FeedPanel()
    let changes = ChangesPanel()
    /// The Family Connector, when it runs and has let Coldfall in.
    let connector = ConnectorWatch()

    // MARK: - two desks side by side

    /// The desk shown next to the one on screen, if any. It is a whole desk
    /// with its own agent, not a pane of the first.
    /// One place in the grid of desks on screen.
    final class DeskSlot {
        let view = NSView()
        var session: DeskSession?
    }
    /// The desks on screen, in order. Always at least one place; the one at
    /// `keySlot` holds `visible`, the desk the keys, the list and the tabs
    /// are on.
    var slots = [DeskSlot()]
    var keySlot = 0
    /// Desks in windows of their own (see DeskWindows.swift).
    var deskWindows: [String: DeskWindow] = [:]
    /// Set as Coldfall quits, so the desk windows closing with it are remembered.
    var quittingNow = false
    let deskSplit = DeskGridView()

    var besideMenu = NSMenu(title: "Open Beside")
    // MARK: tab order and tab groups (TabLayout in the core)

    /// The row's tabs as last drawn, folded ones left out.
    var tabRow: [String] = []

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
    var snapshotting: Set<String> = []

    // MARK: - Drip, in the notch

    let drip = DripWindow()
    let ask = AssistantPanel()
    var mainClosed = false
    let askKey = GlobalKey()
    var companion = Companion()

    // MARK: - an agent with no desk yet (NewAgents)

    var newAgents: [NewAgents.Found] = []
    var newAgentsBusy = false

    // MARK: - the Claude setup check (SetupCheck)

    var setupBusy = false
    /// First asked about two minutes in, clear of everything a launch does.
    var setupLast = Date().addingTimeInterval(-480)

    // MARK: - "wrap up?" (WrapNote)

    /// Desks with the note up, and how often each was summarised this week.
    var wrapNotes: [String: Int] = [:]
    let wrapReader = WrapNote.Reader()
    var wrapBusy = false
    /// First looked at a minute in, clear of everything a launch does.
    var wrapLast = Date().addingTimeInterval(-540)

    // MARK: - helper agents (Helpers)

    var helperReaders: [String: Helpers.Reader] = [:]
    var helperLists: [String: [Helpers.Helper]] = [:]
    var helpersWindows: [String: HelpersWindow] = [:]
    var helpersBusy = false

    // MARK: - Antigravity's and Codex's quota (QuotaProbe)

    var quotaBusy = false
    /// First asked half a minute in, once the login shell's PATH is known.
    var quotaLast = Date().addingTimeInterval(-570)

    // MARK: - pull requests (PRWatch)

    /// The last answer for each folder asked about, as alerts.
    var prAlerts: [PRWatch.Alert] = []
    /// Claude sourcing (SourcingUI.swift): what GitHub said last, and the pass.
    var sourcingTasks: [Sourcing.Task] = []
    var sourcingProposals: [Sourcing.Proposal] = []
    var sourcingBusy = false
    var sourcingLast = Date.distantPast
    var sourcingMe: String?
    /// The state each desk's banner was last posted for, so one state is one banner.
    var prBannered: [String: String] = [:]
    var prBusy = false
    var prLast = Date.distantPast

    /// The question last answered from a card, per desk.
    var lastAnswer: [String: (asked: Prompt, at: Date)] = [:]

    /// Memory per desk, sampled every five seconds from one `ps` call off the
    /// main thread. Cheap enough to leave on, and it answers "which desk is
    /// the heavy one" before you have to go looking in Activity Monitor.
    var memory: [String: String] = [:]
    var memoryTimer: Timer?
    var memoryBusy = false
    var memoryTick = 0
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

    // MARK: - the Mac's memory (MacMemory)

    let memoryWindow = MemoryWindow()
    var macStats: MacMemory.Stats?
    var macOwners: [MacMemory.Owner] = []
    /// What "Stop What It Started" would end, per running desk (kb).
    var macStarted: [String: Int] = [:]
    var macLevel: MacMemory.Level = .fine
    var macBusy = false
    let launched = Date()
    /// Running desks whose agent is an older build than the installed one.
    var agentBehind: [String: AgentBuild.Behind] = [:]
    /// Held desks started by a Coldfall that has quit (LocalNetwork).
    var cutOff: Set<String> = []
    var macTimer: Timer?
    var leftovers = Leftovers()
    var criticalSince: Date?
    var lastHeal: Date?
    /// What Coldfall did about memory by itself, newest last.
    var healLog: [String] = []
    var memoryCardDismissed = false
    /// Snapshots only: every desk gets its buttons, as if running.
    var memoryDemo = false

    /// Every 15 seconds, off the main thread and never two at once: the
    /// Mac's state, one `ps` table, who holds what, and what desks started.
    // MARK: - other machines (RemoteDesk)

    /// Whether each host a desk runs on answered the last time it was asked.
    var hostAnswers: [String: Bool] = [:]
    /// Signals and transcripts from those machines (RemoteLink).
    let remote = RemoteLink()
    var hostBusy = false
    var hostTimer: Timer?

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
        let pending = ui.restartAfterUpdate?.desks ?? []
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
            let app = LocalNetwork.responsible(for: getpid())
            let cut = Set(heldNames.filter { name in
                Holder.heldPid(desk: name).map { LocalNetwork.cutOff(desk: LocalNetwork.responsible(for: $0), app: app) } ?? false
            })
            // Only while an update left desks to restart.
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

    // MARK: - panes

    @objc func splitRight() { addPane(vertical: true) }
    @objc func splitDown()  { addPane(vertical: false) }

    /// A desk keeps one axis. The first split chooses it; a later split in the
    /// other direction joins the existing one rather than nesting, and says so
    /// once instead of silently doing something else than the menu promised.
    func addPane(vertical: Bool) {
        guard let s = activeSession else { return }
        if s.panes.count > 1 && s.isVertical != vertical && !warnedAboutAxis {
            warnedAboutAxis = true
            let a = NSAlert()
            a.messageText = "This desk is already split \(s.isVertical ? "into columns" : "into rows")"
            a.informativeText = "Panes in a desk share one axis, so this one joins the "
                + "existing split instead of nesting inside a pane.\n\n"
                + "Nested splits are on the roadmap if people want them."
            a.addButton(withTitle: "OK")
            a.runModal()
        }
        guard s.split(vertical: vertical) != nil else {
            NSSound.beep(); return          // four panes is the ceiling
        }
        updateTermHeader()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }
    var warnedAboutAxis = false

    /// Closing a pane kills its process. For a shell that costs nothing; for the
    /// agent it throws away a session that may have been running for hours, so
    /// that one asks.
    @objc func closePane() {
        // cmd-w closes the innermost thing, the way every terminal does it: the
        // pane if there is more than one, otherwise the window. Beeping here
        // instead would quietly take cmd-w away from closing the window at all.
        // The second desk's only pane: off the screen, still running.
        if slots.count > 1, let v = visible, v.panes.count < 2 { closeBeside(); return }
        guard let s = activeSession, s.panes.count > 1 else {
            window.performClose(nil); return
        }
        if s.focusedPane.isAgent {
            let a = NSAlert()
            a.messageText = "Close the agent pane?"
            a.informativeText = "This is \(s.desk.name)'s own session, not a shell. "
                + "Closing it ends the agent and loses its context. The other panes stay."
            a.addButton(withTitle: "Close Agent")
            a.addButton(withTitle: "Cancel")
            a.buttons.first?.hasDestructiveAction = true
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        _ = s.closeFocused()
        updateTermHeader()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }

    /// One pane filling the desk; again to bring the others back.
    @objc func zoomPane() {
        guard let s = activeSession else { return }
        s.toggleZoom()
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }
    @objc func nextPane() { cyclePane(1) }
    @objc func prevPane() { cyclePane(-1) }
    func cyclePane(_ d: Int) {
        guard let s = activeSession, s.panes.count > 1 else { return }
        s.cycleFocus(d)
        window.makeFirstResponder(s.focusedPane.terminal.view)
    }

    /// Clicking a pane focuses it. SwiftTerm takes first responder itself, so
    /// this only has to keep the ring in step with where the keystrokes go.
    func watchPaneClicks() {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] ev in
            guard let self, ev.window === self.window else { return ev }
            let pt = ev.locationInWindow
            for s in self.onScreen {
                for (i, p) in s.panes.enumerated()
                where p.box.superview != nil
                    && p.box.convert(p.box.bounds, to: nil).contains(pt) {
                    if s.panes.count > 1 { s.focus(i) }
                    // With several desks on screen, the one clicked has the
                    // keys, and the list and the tabs follow it.
                    if s !== self.visible, let k = self.slotIndex(of: s) { self.focusSlot(k, takeKeys: false) }
                    return ev
                }
            }
            return ev
        }
    }
    var clickMonitor: Any?

    var meterPanel: MeterPanel?
    @objc func openMeter() {
        if meterPanel == nil { meterPanel = MeterPanel() } else { meterPanel?.reload() }
        meterPanel?.showWindow(nil)
        meterPanel?.window?.makeKeyAndOrderFront(nil)
    }

    var mailPanel: MailboxPanel?
    @objc func openMailbox() {
        let from = visible?.desk.name ?? "you"
        let cwd = visible?.desk.resolvedCwd ?? NSHomeDirectory()
        if mailPanel == nil { mailPanel = MailboxPanel(cwd: cwd, from: from) }
        mailPanel?.showWindow(nil)
        mailPanel?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - the reader: a pane by default, its own window when popped out

    var readerWindow: NSWindow?
    private let readerWindowBox = NSView()

    /// Pin a view to every edge of a container.
    func mount(_ v: NSView, in box: NSView) {
        v.removeFromSuperview()
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: box.topAnchor),
            v.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
    }

    private func ensureReaderWindow() {
        guard readerWindow == nil else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 900),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentView = readerWindowBox
        w.title = "Files"
        Theme.apply(to: w)
        w.isReleasedWhenClosed = false
        w.delegate = self
        if let main = window {
            w.setFrameOrigin(NSPoint(x: main.frame.maxX + 12, y: main.frame.origin.y))
        }
        readerWindow = w
    }

    /// Put the reader back in the pane beside the terminal.
    func dockReader(show: Bool) {
        reader.poppedOut = false
        readerWindow?.orderOut(nil)       // orderOut, not close: close would re-enter here
        ui.readerPoppedOut = false
        // Asked for, it takes the column back from Activity. Its window merely
        // closed, Activity stays where it is.
        if show { ui.activityShown = false }
        ui.readerHidden = !show
        ui.save()
        applyRightPane()
    }

    /// Move the reader into its own window — for a second screen.
    func popOutReader() {
        ensureReaderWindow()
        mount(reader, in: readerWindowBox)
        reader.poppedOut = true
        ui.readerPoppedOut = true
        // The pane collapses (unless Activity is in it), but the user's hidden/shown preference is left
        // alone so docking back restores it.
        ui.save()
        applyRightPane()
        readerWindow?.makeKeyAndOrderFront(nil)
    }

    /// Closing the popped-out window docks the reader back rather than
    /// throwing its tabs away. It comes back hidden: closing meant "out of the
    /// way", and cmd-opt-B shows it again.
    func windowWillClose(_ n: Notification) {
        guard (n.object as? NSWindow) === readerWindow, reader.poppedOut else { return }
        DispatchQueue.main.async { self.dockReader(show: false) }
    }

    func openReader(_ url: URL, line: Int? = nil) {
        // Opening a file means the reader, not Activity.
        if ui.activityShown { ui.activityShown = false; ui.save(); applyRightPane() }
        reader.open(url, line: line)
        if reader.poppedOut {
            ensureReaderWindow()
            readerWindow?.makeKeyAndOrderFront(nil)
        } else if readerPane.isHidden {
            setReaderPaneHidden(false)    // opening a file on purpose shows the reader
        }
    }

    // MARK: - layout toggles: cmd-B, cmd-opt-B, cmd-J — VS Code's keys

    @objc func toggleRail() {
        rail.isHidden.toggle()
        ui.railHidden = rail.isHidden
        ui.save()
        split.adjustSubviews()
        split.needsDisplay = true
        refreshToggles()
    }

    // MARK: - Activity, in the reader's column (ActivityView)

    let activity = ActivityView()
    var activityLimits: [VendorLimits] = []
    var activityLimitsAt = Date.distantPast
    var activityLimitsBusy = false

    @objc func toggleReader() {
        if reader.poppedOut { dockReader(show: true); return }
        // With Activity in the column, the reader isn't showing: show it.
        if ui.activityShown { ui.activityShown = false; setReaderPaneHidden(false); return }
        setReaderPaneHidden(!ui.readerHidden)
    }

    func setReaderPaneHidden(_ h: Bool) {
        ui.readerHidden = h
        ui.save()
        applyRightPane()
    }

    /// The reader's width when it was last on screen, to put it back at.
    var readerWidth: CGFloat = 0

    /// Put the reader pane in the split, or take it out.
    ///
    /// Hiding it in place was not enough: the split view kept drawing the
    /// divider for the hidden pane where it used to be, a dark line down the
    /// middle of the terminal. Out of the split, there is no divider to draw.
    func placeReaderPane(shown: Bool) {
        readerPane.isHidden = !shown
        let inSplit = readerPane.superview === split
        if !shown, inSplit {
            if readerPane.frame.width > 0 { readerWidth = readerPane.frame.width }
            split.removeArrangedSubview(readerPane)
            readerPane.removeFromSuperview()
            split.adjustSubviews()
        } else if shown, !inSplit {
            split.addArrangedSubview(readerPane)
            split.adjustSubviews()
            let w = split.bounds.width
            let want = readerWidth > 0 ? readerWidth : max(300, min(520, w * 0.34))
            split.setPosition(w - want, ofDividerAt: 1)
        } else {
            split.adjustSubviews()
        }
        split.needsDisplay = true
    }

    @objc func toggleMeter() {
        let h = !meter.isHidden
        meter.isHidden = h
        meterZero.isActive = h
        ui.meterHidden = h
        ui.save()
        refreshToggles()
    }

    @objc func popOutOrDock() {
        if reader.poppedOut { dockReader(show: true) } else { popOutReader() }
    }

    func refreshToggles() {
        strip.setShowing(rail: !rail.isHidden,
                         reader: reader.poppedOut || (!readerPane.isHidden && !ui.activityShown),
                         meter: !meter.isHidden)
    }

    /// Restore the layout the user left, from ui.json.
    func applySavedLayout() {
        rail.isHidden = ui.railHidden
        meter.isHidden = ui.meterHidden
        meterZero.isActive = ui.meterHidden
        if ui.readerPoppedOut, !ui.simple { popOutReader() } else { applyRightPane() }
        applySimple()
        split.adjustSubviews()
        refreshToggles()
    }

    var deskUnderTabs: NSLayoutConstraint!
    var deskAtTop: NSLayoutConstraint!
    var simpleItem: NSMenuItem?

    /// The simple window: the desk list and the desk, nothing else. The
    /// tabs, the explorer, the reader, the meter and the layout buttons go;
    /// your own settings for each are kept for when you switch back.
    func applySimple() {
        let s = ui.simple
        sidebar.simple = s
        rail.isHidden = s ? false : ui.railHidden
        applyRailOrder()
        tabs.isHidden = s
        deskUnderTabs.isActive = !s
        deskAtTop.isActive = s
        meter.isHidden = s || ui.meterHidden
        meterZero.isActive = s || ui.meterHidden
        strip.setSimple(s)
        simpleItem?.state = s ? .on : .off
    }

    @objc func toggleSimple() {
        ui.simple.toggle(); ui.save()
        toggleSimpleApplied()
    }

    /// Lay the window out for `ui.simple` as it now stands.
    func toggleSimpleApplied() {
        applyRightPane()
        applySimple()
        split.adjustSubviews()
        refreshToggles()
        fitRail()
    }

    /// The simple window's New desk: Welcome's first-desk step, for one more.
    @objc func newDeskFromWelcome() {
        WelcomeWindow.startStep = 2
        showWelcome()
        WelcomeWindow.startStep = 1
    }

    /// The desk in a --snapshot, which starts no session to be visible.
    var snapDesk: String?

    // LocalProcessTerminalViewDelegate
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    /// An agent's terminal title is its own word for what it is working on.
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard let s = sessions.values.first(where: { $0.agent.view === source && !$0.agentGone }) else { return }
        s.title = DeskDetail.title(title, desk: s.desk.name, runtime: s.desk.runtime)
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { paneExited(source) }

    /// A pane's program ended, whichever terminal drew it.
    func paneExited(_ source: NSView) {
        // A desk exiting is not the app exiting, and a PANE exiting is not the
        // desk exiting. Typing `exit` in a shell pane should close that pane and
        // leave the agent next to it untouched.
        guard let entry = sessions.first(where: { s in
            s.value.panes.contains(where: { $0.terminal.view === source })
        }) else { return }

        if entry.value.panes.count > 1 {
            // The agent pane going leaves a shell that must not be mistaken
            // for the agent by Wrap Up or "run this in the desk".
            if entry.value.panes.first?.terminal.view === source { entry.value.agentGone = true }
            entry.value.drop(view: source)
            if entry.value === visible {
                updateTermHeader()
                window.makeFirstResponder(entry.value.focusedPane.terminal.view)
            }
            return
        }
        if slots.count > 1, let k = slotIndex(of: entry.value) { closeSlot(k) }
        sessions.removeValue(forKey: entry.key)
    }

    /// Only once the main window itself was closed. macOS also asks when a
    /// small panel goes away while that window is hidden or minimized, and
    /// answering yes then quit Coldfall from under its desks.
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool {
        guard mainClosed else { return false }
        ExitLog.note("the last window closed: quitting follows")
        return true
    }

    /// The question itself, apart so a snapshot can draw it.
    func quitAlert(_ held: [String]) -> NSAlert {
        let t = QuitPrompt.text(desks: held)
        let alert = NSAlert()
        alert.messageText = t.title
        alert.informativeText = t.body
        alert.addButton(withTitle: t.keep)
        alert.addButton(withTitle: t.end)
        alert.addButton(withTitle: "Cancel")
        alert.buttons[2].keyEquivalent = "\u{1b}"
        return alert
    }

    /// Quitting with held desks running asks whether they keep going. Keep
    /// is the default: it's the point of holding them. Nothing to ask when
    /// no desk is held, or when an update is relaunching Coldfall, which
    /// keeps them.
    func applicationWillTerminate(_ n: Notification) { quittingNow = true; remote.stop() }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        // A file edited in the reader and not saved: asked about first.
        if reader.hasUnsavedEdits, !SelfUpdate.relaunching {
            if !reader.settleEdits() { ExitLog.note("quit cancelled: changes not saved in the reader"); return .terminateCancel }
        }
        let held = desks.map(\.name).filter { n in
            guard let s = sessions[n], s.started, s.isHeld else { return false }
            return Holder.isHeld(desk: n)
        }
        guard !held.isEmpty, !SelfUpdate.relaunching else {
            ExitLog.leaving(SelfUpdate.relaunching ? "quit to relaunch after an update" : "quit, no held desks to ask about")
            return .terminateNow
        }
        ExitLog.note("quit asked for, \(held.count) held desks: showing the keep or end question")
        switch quitAlert(held).runModal() {
        case .alertFirstButtonReturn:
            ExitLog.leaving("quit: desks kept running")
            return .terminateNow
        case .alertSecondButtonReturn:
            ExitLog.leaving("quit: \(held.count) held desks ended, by the answer to the question")
            for n in held { Holder.end(desk: n) }
            // Ended on purpose: nothing to offer back next time.
            ui.runningDesks.removeAll { held.contains($0) }
            ui.save()
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}

/// Tab in the New File box fills in the suggested name.
final class TabFill: NSObject, NSTextFieldDelegate {
    let name: String?
    init(_ name: String?) { self.name = name }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.insertTab(_:)), let n = name, textView.string.isEmpty else { return false }
        textView.string = n
        return true
    }
}
