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

    @objc func openPromptHelper() {
        if promptHelper == nil { promptHelper = PromptHelper() }
        promptHelper?.showWindow(nil)
        promptHelper?.window?.makeKeyAndOrderFront(nil)
    }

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

    func applicationDidFinishLaunching(_ n: Notification) {
        Controller.shared = self
        // `--pair-phone`: open Face ID pairing at launch, as Settings' Set Up a
        // Phone does (for trying it with a browser's virtual authenticator).
        if CommandLine.arguments.contains("--pair-phone") { PhoneKey.openPairing() }
        ExitLog.onMemoryMark = { [weak self] bytes, mark in
            guard let t = MemoryUse.notice(bytes, mark: mark) else { return }
            self?.notifier.notice(id: "memory", title: t.title, body: t.body)
        }
        if !CommandLine.arguments.contains("--snapshot") {
            noNap = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                          reason: "Watching desks and answering coldfall-cli")
        }
        #if COLDFALL_GHOSTTY
        // `--ghostty-demo [command]`: one Ghostty terminal in a window and
        // nothing else: no desks, no rail. For trying the new terminal by
        // hand before it becomes a pane. With COLDFALL_GHOSTTY_SELFTEST set
        // to a file, it types a line, writes the screen's text there and quits.
        // `--ghostty-held <program>`: a held desk drawn by Ghostty, its state
        // read through the holder. With COLDFALL_GHOSTTY_SELFTEST set, it
        // answers the program's question with "2" after a few seconds, then
        // quits; the states it went through are printed as they change.
        if let k = CommandLine.arguments.firstIndex(of: "--ghostty-held"), k + 1 < CommandLine.arguments.count {
            guard let holder = Pane.holderPath, Holder.ensureRoot(),
                  let d = GhosttyDemo.openHeld(program: CommandLine.arguments[k + 1], holder: holder) else {
                FileHandle.standardError.write("The held Ghostty desk couldn't start.\n".data(using: .utf8)!)
                exit(1)
            }
            if ProcessInfo.processInfo.environment["COLDFALL_GHOSTTY_SELFTEST"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { d.view.send(text: "2") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 11) {
                    print("screen: " + d.view.screenText(lines: 12).replacingOccurrences(of: "\n", with: " | ")); fflush(stdout)
                    _ = Holder.end(desk: "ghostty-demo")
                    d.stop()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { exit(0) }
                }
            }
            return
        }
        if let k = CommandLine.arguments.firstIndex(of: "--ghostty-demo") {
            let cmd = k + 1 < CommandLine.arguments.count ? CommandLine.arguments[k + 1] : "/bin/zsh -l"
            guard let v = GhosttyDemo.open(command: cmd) else {
                FileHandle.standardError.write("Ghostty's terminal couldn't start.\n".data(using: .utf8)!)
                exit(1)
            }
            if let out = ProcessInfo.processInfo.environment["COLDFALL_GHOSTTY_SELFTEST"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { v.send(text: "typed by the self test\r") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    try? v.screenText(lines: 40).write(toFile: out, atomically: true, encoding: .utf8)
                    if let w = GhosttyDemo.window {
                        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                        p.arguments = ["-x", "-o", "-l\(w.windowNumber)", out + ".png"]
                        try? p.run(); p.waitUntilExit()
                    }
                    exit(0)
                }
            }
            return
        }
        #endif
        // Before anything builds a row.
        // In the rail's order, so cmd-1..9 match what is on screen even when
        // a group's desks are scattered through the file.
        desks = DeskOrder.grouped(DeskConfig.load())
        // `--snapshot ... --desks <file.toml>`: picture a made-up desk list
        // instead of the real one. Only with --snapshot, which never saves.
        let args = CommandLine.arguments
        if args.contains("--snapshot"), let k = args.firstIndex(of: "--desks"), k + 1 < args.count {
            desks = DeskOrder.grouped(DeskConfig.load(path: args[k + 1]))
        }
        // `--snapshot ... --reader-hidden`: as if the reader were toggled off.
        // Not saved; snapshots never write the user's layout.
        if args.contains("--snapshot"), args.contains("--reader-hidden") { ui.readerHidden = true }
        // `--activity`: the right-hand column showing Activity.
        if args.contains("--snapshot") {
            ui.activityShown = args.contains("--activity")
            // The reader's own window would be saved to the real layout.
            if ui.readerPoppedOut { ui.readerPoppedOut = false; ui.readerHidden = true }
        }
        // `--desks-on-top` and `--meter-hidden`, for pictures of made-up
        // desks: the rail's desks above the tree, and no real usage numbers.
        if args.contains("--snapshot"), args.contains("--desks-on-top") { ui.treeOnTop = false }
        if args.contains("--snapshot"), args.contains("--meter-hidden") { ui.meterHidden = true }
        if args.contains("--snapshot"), args.contains("--simple") { ui.simple = true }
        let firstRun = desks.isEmpty || !ui.seenWelcome
        if desks.isEmpty {
            DeskConfig.writeStarter()
            // The theme was read before this file existed. Read it again, or
            // the first launch, the one that counts, ignores the starter's.
            Theme.applyGlobally()
            desks = DeskOrder.grouped(DeskConfig.load())
        }
        if desks.isEmpty {
            desks = [Desk(name: "shell", command: "exec zsh -l")]
        }

        // Size to the screen so the resize corner is always reachable. The window
        // was opening taller than the display, which made it look unresizable.
        let vis = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        // `COLDFALL_WINDOW=1500x900` asks for another size, for pictures.
        let asked = (ProcessInfo.processInfo.environment["COLDFALL_WINDOW"] ?? "").split(separator: "x").compactMap { Double($0) }
        let frame = NSRect(x: 0, y: 0,
                           width: min(asked.count == 2 ? asked[0] : 1240, vis.width - 40),
                           height: min(asked.count == 2 ? asked[1] : 820, vis.height - 40))
        window = NSWindow(contentRect: frame,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Project Coldfall"
        window.titlebarAppearsTransparent = true

        // Left rail: desks on top, folder tree beneath, with a DRAGGABLE divider.
        // A fixed desk height starved the tree once the list got long.
        deskScroll.documentView = sidebar
        deskScroll.hasVerticalScroller = true
        deskScroll.drawsBackground = false
        deskScroll.automaticallyAdjustsContentInsets = false

        rail = SoftSplitView()
        rail.delegate = self
        rail.isVertical = false          // stacked, so the divider is horizontal
        rail.dividerStyle = .thin
        applyRailOrder()
        rail.wantsLayer = true
        Theme.paint(rail, Theme.ui.sidebar)

        split.delegate = self
        split.isVertical = true
        split.dividerStyle = .thin
        // Rail | terminal | reader. The reader used to live in a separate
        // floating window you had to arrange by hand; VS Code shows files
        // inside the window, beside the sidebar. It can still pop out.
        // The desks on screen: one, or several side by side.
        deskSplit.translatesAutoresizingMaskIntoConstraints = false
        deskSplit.set(slots.map(\.view))
        center.addSubview(tabs); center.addSubview(deskSplit)
        // The cards bring their own gap; this keeps them off the window's edges.
        let inset: CGFloat = 4
        deskUnderTabs = deskSplit.topAnchor.constraint(equalTo: tabs.bottomAnchor)
        deskAtTop = deskSplit.topAnchor.constraint(equalTo: center.topAnchor, constant: inset)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: center.topAnchor),
            tabs.leadingAnchor.constraint(equalTo: center.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: center.trailingAnchor),
            deskUnderTabs,
            deskSplit.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: inset),
            deskSplit.trailingAnchor.constraint(equalTo: center.trailingAnchor, constant: -inset),
            deskSplit.bottomAnchor.constraint(equalTo: center.bottomAnchor, constant: -inset),
        ])
        Theme.paint(readerPane, Theme.ui.editor)
        split.addArrangedSubview(rail)
        split.addArrangedSubview(center)
        split.addArrangedSubview(readerPane)
        // Meter along the bottom, under both panes.
        let outer = NSView()
        split.translatesAutoresizingMaskIntoConstraints = false
        meter.translatesAutoresizingMaskIntoConstraints = false
        outer.addSubview(strip); outer.addSubview(split); outer.addSubview(meter)
        // The system title would be drawn over the rail; the strip shows it
        // centred instead.
        window.titleVisibility = .hidden
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: outer.topAnchor),
            strip.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
            // The standard titlebar height, so the traffic lights sit centred.
            strip.heightAnchor.constraint(equalToConstant: 28),
            split.topAnchor.constraint(equalTo: strip.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
            meter.topAnchor.constraint(equalTo: split.bottomAnchor),
            meter.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            meter.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
            meter.bottomAnchor.constraint(equalTo: outer.bottomAnchor),
        ])
        meterZero = meter.heightAnchor.constraint(equalToConstant: 0)
        meterZero.priority = .required
        window.contentView = outer
        applySavedLayout()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let w = self.window.contentView?.bounds.width ?? frame.width
            self.split.setPosition(240, ofDividerAt: 0)
            // The reader takes about a third, never less than it needs to be
            // readable, never so much that the terminal is squeezed.
            let readerW = max(300, min(520, w * 0.34))
            if self.readerPane.superview === self.split {
                self.split.setPosition(w - readerW, ofDividerAt: 1)
            } else {
                self.readerWidth = readerW    // for when it is shown
            }
            // Desks first, as much as they need up to 70%; the tree keeps the rest.
            self.fitRail()
        }

        tree.onOpen = { [weak self] url in self?.openReader(url) }
        tree.onNewFile = { [weak self] in self?.newFileInDesk() }
        strip.onSearch = { [weak self] in self?.openPalette() }
        strip.onToggleRail = { [weak self] in self?.toggleRail() }
        strip.onToggleReader = { [weak self] in self?.toggleReader() }
        strip.onToggleMeter = { [weak self] in self?.toggleMeter() }
        strip.onToggleActivity = { [weak self] in self?.toggleActivity() }
        activity.onAnswer = { [weak self] n, p, o in self?.answer(desk: n, asked: p, with: o) }
        activity.onOpen = { [weak self] n in self?.showDesk(named: n) }
        activity.onNeedsYou = { [weak self] in self?.openFeed() }
        activity.onMain = { [weak self] n in
            guard let self else { return }
            switch n.kind {
            case .memory: self.openMemory()
            case .pullRequest:
                guard let a = self.prShown.first(where: { $0.desk == n.desk }), let u = URL(string: a.pr.url), u.scheme == "https" else { self.openFeed(); return }
                NSWorkspace.shared.open(u)
            case .newAgent: if let a = self.newAgents.first(where: { $0.agent.name == n.desk }) { self.settleNewAgent(a, add: true) }
            default: self.openFeed()
            }
        }
        activity.onDismiss = { [weak self] n in
            guard let self else { return }
            switch n.kind {
            case .reminder, .stayedOpen: self.feed.onDismiss?(n.desk)
            case .memory: self.feed.onDismiss?(MemoryWindow.card)
            case .pullRequest: if let a = self.prShown.first(where: { $0.desk == n.desk }) { self.feed.onDismissPR?(a) }
            case .newAgent: if let a = self.newAgents.first(where: { $0.agent.name == n.desk }) { self.settleNewAgent(a, add: false) }
            case .setup: self.feed.onDismissSetup?(self.ui.setup.shown(now: Date().timeIntervalSince1970))
            default: return
            }
            // The press is still being let go of: draw it on the next turn.
            DispatchQueue.main.async { self.refreshActivity() }
        }
        activity.onHelpers = { [weak self] n in self?.showHelpers(n) }
        strip.onUpdate = { [weak self] in self?.updates.openRelease() }
        DeskSession.onHeaderDrag = { [weak self] s, pt, dropped in self?.headerDragged(s, to: pt, dropped: dropped) }
        DeskSession.onPaneAction = { [weak self] s, a in
            guard let self else { return }
            // The button's own desk, when several are on screen.
            if s !== self.visible, let k = self.slotIndex(of: s) { self.focusSlot(k) }
            switch a {
            case .splitRight: self.splitRight()
            case .splitDown: self.splitDown()
            case .close: self.closePane()
            case .zoom: self.zoomPane()
            case .helpers: self.showHelpers(s.desk.name)
            }
        }
        sidebar.onBesideDesk = { [weak self] i in self?.openBeside(i) }
        sidebar.onWindowDesk = { [weak self] i in
            guard let self, self.desks.indices.contains(i) else { return }
            let n = self.desks[i].name
            if self.deskWindows[n] != nil { self.popIn(n) } else { self.popOut(n) }
        }
        DeskSession.onPaneExit = { [weak self] v in self?.paneExited(v) }
        DeskSession.onOpenFile = { [weak self] t in
            if t.kind == .folder { self?.openShell(in: t.path) }
            else { self?.openReader(URL(fileURLWithPath: t.path), line: t.line) }
        }
        tabs.onPromptHelper = { [weak self] in self?.openPromptHelper() }
        tabs.onSelect = { [weak self] n in
            guard let self, let i = self.deskIndex(n) else { return }
            self.open(i)
        }
        tabs.onMenu = { [weak self] n in self?.tabMenu(n) }
        tabs.onStop = { [weak self] n in
            guard let self, let i = self.deskIndex(n) else { return }
            self.stopDesk(i)
        }
        tabs.plusMenu = { [weak self] in self?.tabPlusMenu() }
        tabs.onTearOff = { [weak self] name, at in self?.popOut(name, droppedAt: at) }
        tabs.onMove = { [weak self] name, before, into in
            self?.changeTabs { $0.move(name, before: before, shown: self?.tabRow ?? [], into: into) }
        }
        tabs.onToggleGroup = { [weak self] g in self?.changeTabs { $0.toggle(g) } }
        tabs.onGroupMenu = { [weak self] g in self?.tabGroupMenu(g) }
        reader.onPopToggle = { [weak self] in self?.popOutOrDock() }
        palette.onPickDesk = { [weak self] i in self?.open(i) }
        palette.onPickFile = { [weak self] u in self?.openReader(u) }
        palette.deskMenu = { [weak self] in
            guard let self else { return nil }
            let name = self.visible?.desk.name ?? self.waitingName
            guard let n = name, let i = self.deskIndex(n), let m = self.sidebar.actionMenu(for: i) else { return nil }
            return (n, m)
        }
        meter.onClick = { [weak self] in self?.openMeter() }
        meter.onNeedsYou = { [weak self] in self?.openFeed() }
        feed.items = { [weak self] in self?.feedItems() ?? [] }
        feed.onSourcing = { [weak self] k, n in
            guard let self else { return nil }
            if let a = self.newAgents.first(where: { $0.key == k }) { self.settleNewAgent(a, add: n == 0); return nil }
            return self.sourcingChoice(k, n)
        }
        sidebar.sourcingDesks = Set(Sourcing.load().taken.map(\.desk))
        sidebar.onPostTaskDesk = { [weak self] i in
            guard let self, self.desks.indices.contains(i) else { return }
            self.postTask(desk: self.desks[i].name)
        }
        sidebar.onSendTaskDesk = { [weak self] i in
            guard let self, self.desks.indices.contains(i) else { return }
            self.sendBackTask(desk: self.desks[i].name)
        }
        tabs.onChanges = { [weak self] in self?.openChanges() }
        // Review comments go the road every send goes: refused while the
        // desk is asking something or you are mid-message there.
        changes.onSend = { [weak self] name, text in
            guard let self else { return (false, "Nothing to send to.") }
            let a = self.inboxSend(name, text: text)
            return (a.outcome == .sent, a.message)
        }
        feed.onGo = { [weak self] n in n == MemoryWindow.card ? self?.openMemory() : self?.showDesk(named: n) }
        feed.onMemory = { [weak self] a in self?.memoryAction(a) }
        feed.onRelay = { [weak self] id, c in self?.relayChoice(id, c) }
        meter.onMac = { [weak self] in self?.openMemory() }
        memoryWindow.onAction = { [weak self] a in self?.memoryAction(a) }
        feed.onAnswer = { [weak self] n, p, o in self?.answer(desk: n, asked: p, with: o) }
        feed.onDismiss = { [weak self] n in
            // The memory card stays down until the Mac recovers and runs short again.
            if n == MemoryWindow.card { self?.memoryCardDismissed = true; return }
            Notice.clear(desk: n); self?.notifier.clearNotice(desk: n)
        }
        feed.onDismissPR = { [weak self] a in
            guard let self else { return }
            self.ui.prDismissed[a.desk] = a.key
            self.ui.save()
            self.notifier.clear(id: "pr." + a.desk)
        }
        feed.onDismissSetup = { [weak self] f in
            guard let self else { return }
            self.ui.setup.dismiss(f.map(\.id), now: Date().timeIntervalSince1970)
            self.ui.save()
            self.notifier.clear(id: "setup")
        }
        feed.onSend = { [weak self] name, text in
            guard let self else { return "Nothing to send to." }
            let a = self.inboxSend(name, text: text)
            return a.outcome == .sent ? "Sent the failing checks to \(name)." : a.message
        }
        feed.family = { [weak self] in self?.connector.items ?? [] }
        feed.onDraft = { [weak self] it, b in self?.draftMenu(for: it, at: b) }
        feed.onRelease = { [weak self] it, done in
            self?.connector.request("release_request", ["draft": it.id]) { note in
                if note == nil { ConnectorWatch.open(it) }
                done(note)
            }
        }
        feed.onSeen = { [weak self] it in self?.connector.request("mark_seen", ["ids": [it.id]]) { _ in } }
        connector.onChange = { [weak self] in
            guard let self else { return }
            self.meter.setFamily(Connector.count(self.connector.items))
        }
        SettingsWindow.connectorSummary = { [weak self] in self?.connector.summary ?? "" }
        SettingsWindow.inboxFacts = { [weak self] in (self?.inboxServer?.name, self?.inboxServer?.served) }
        SettingsWindow.refreshInboxFacts = { [weak self] in self?.inboxServer?.refreshFacts() }
        // Tailscale answered with something new: show it, if Settings is open
        // on that tab and has nothing unsaved to lose.
        NotificationCenter.default.addObserver(forName: .coldfallInboxFacts, object: nil, queue: .main) { [weak self] _ in
            guard let w = self?.settings, w.window?.isVisible == true, w.canRebuild,
                  (w.tabs?.selectedTabViewItem?.identifier as? String) == "General" else { return }
            NotificationCenter.default.post(name: .coldfallReopenSettings, object: "General")
        }
        if !CommandLine.arguments.contains("--snapshot") { connector.start() }
        drip.onClick = { [weak self] in self?.dripClicked() }
        ask.session = { [weak self] in Assistant.session(desks: { self?.desks ?? [] }) }
        ask.deskNamed = { [weak self] q in Assistant.named(in: q, desks: self?.desks ?? []) }
        ask.openDesk = { [weak self] n in self?.comeForward(); self?.showDesk(named: n) }
        ask.onPose = { [weak self] p in
            guard let self else { return }
            self.drip.listening = p == .listening || p == .answered && self.ask.isOpen
            self.drip.talking = p == .thinking ? .working : p == .answered ? .done : nil
            if p == .answered { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.drip.talking == .done { self.drip.talking = nil } } }
            self.drip.set(self.companion)
        }
        applyAssistant()
        watchMainWindow()
        drip.cards = { [weak self] in self?.dripHand() ?? DripCards.Hand(cards: [], more: 0) }
        drip.onCard = { [weak self] c in
            guard let self else { return }
            self.comeForward()
            if let d = c.desk { self.showDesk(named: d) } else if let n = c.need { self.activity.onMain?(n) }
        }
        drip.onAnswer = { [weak self] c, o in
            guard let self, let p = c.need?.prompt, let d = c.desk else { return "It has moved on. Click to open the desk." }
            return self.answer(desk: d, asked: p, with: o)
        }
        drip.onDismiss = { [weak self] c in if let n = c.need { self?.activity.onDismiss?(n) } }
        drip.onMore = { [weak self] in
            guard let self else { return }
            self.comeForward()
            if !self.activityShowing { self.toggleActivity() }
        }
        applyDrip()
        meter.onReport = { [weak self] r in self?.applyBudgets(r) }

        FileNode.showHidden = ui.showHiddenFiles
        // The VS Code behaviour: files the agent touches open themselves.
        watcher.onChanged = { [weak self] urls in
            guard let self else { return }
            for u in urls.prefix(3) { self.reader.openFromAgent(u) }
            // Files an agent touches still open as tabs, but if the user hid
            // the reader they meant it: an agent's edit does not force it back.
            if !urls.isEmpty, self.reader.poppedOut, self.readerWindow?.isVisible != true {
                self.readerWindow?.orderFront(nil)
            }
            self.tree.refresh(changed: urls)
        }

        sidebar.collapsed = Set(ui.collapsed)
        sidebar.startedDesks = ui.startedSoFar
        sidebar.liveOn = ui.liveRail
        sidebar.onToggleLive = { [weak self] in self?.toggleLiveRail() }
        sidebar.onSelectGroup = { [weak self] g in self?.goToGroup(g) }
        sidebar.onPinDesk = { [weak self] i, on in self?.pinDesk(i, on) }
        sidebar.onColorDesk = { [weak self] i, c in self?.colorDesk(i, c) }
        sidebar.onAddOffer = { [weak self] rt in self?.addOfferedDesk(rt) }
        sidebar.onDismissOffer = { [weak self] rt in self?.dismissOffer(rt) }
        sidebar.build(desks: desks)
        sidebar.onToggleGroup = { [weak self] g in self?.toggleGroup(g) }
        sidebar.onRenameGroup = { [weak self] g in self?.renameGroup(g) }
        sidebar.onRemoveDesk = { [weak self] i in self?.removeDesk(i) }
        sidebar.onMakeDefault = { [weak self] i in self?.makeDefault(i) }
        sidebar.onRevealAgent = { [weak self] i in self?.revealAgent(i) }
        sidebar.onSelect = { [weak self] i in self?.open(i) }
        sidebar.onRenameDesk = { [weak self] i in self?.renameDesk(i) }
        sidebar.onMcpDesk = { [weak self] i in self?.editMcp(i) }
        sidebar.onInventoryDesk = { [weak self] i in self?.showInventory(i) }
        sidebar.onHideDesk = { [weak self] i in self?.hideDesk(i) }
        NotificationCenter.default.addObserver(forName: .coldfallOpenUninstall, object: nil, queue: .main) {
            [weak self] _ in self?.openUninstall()
        }
        NotificationCenter.default.addObserver(forName: .coldfallConfirmStartChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.confirmStart = on
            self.ui.save()
        }
        sidebar.onOpenNews = { [weak self] c in
            if let u = c.url, let url = URL(string: u) { NSWorkspace.shared.open(url) }
            self?.ui.agentUpdates[c.runtime] = nil; self?.ui.save(); self?.showAgentNews()
        }
        sidebar.onDismissNews = { [weak self] c in
            self?.ui.agentUpdates[c.runtime] = nil; self?.ui.save(); self?.showAgentNews()
        }
        // The switch lives in Settings; the state lives here, and is what
        // gets saved, so Settings says what to set rather than writing it.
        NotificationCenter.default.addObserver(forName: .coldfallFreshStartChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.offerFreshStart = on
            if !on { self.wrapNotes = [:] }
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallReopenSettings, object: nil, queue: .main) {
            [weak self] n in
            guard let self else { return }
            let frame = self.settings?.window?.frame
            self.settings?.close()
            self.openSettings()
            if let f = frame { self.settings?.window?.setFrame(f, display: true) }
            if let tab = n.object as? String,
               let item = self.settings?.tabs?.tabViewItems.first(where: { ($0.identifier as? String) == tab }) {
                self.settings?.tabs?.selectTabViewItem(item)
            }
        }
        NotificationCenter.default.addObserver(forName: .coldfallInboxChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self else { return }
            if let on = n.object as? Bool { self.ui.inboxOn = on; self.ui.save() }
            self.inboxServer?.stop()
            self.applyInbox()
        }
        NotificationCenter.default.addObserver(forName: .coldfallModelHintsChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.modelHints = on
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallFixCommandsChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.fixCommands = on
            Pane.fixesOn = on
            if on, Pane.fixDir == nil { Pane.installFixHook() }
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallNotifyChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.notifyDesks = on
            self.ui.save()
        }
        // Use Sonnet / Back to Default in the usage window (see DeskModel).
        NotificationCenter.default.addObserver(forName: .coldfallSetDeskModel, object: nil, queue: nil) {
            [weak self] n in
            guard let self, let m = n.object as? [String: String], let name = m["desk"],
                  let i = self.desks.firstIndex(where: { $0.name == name }) else { return }
            let model = m["model"].flatMap { $0.isEmpty ? nil : $0 }
            guard self.desks[i].model != model else { return }
            self.desks = DeskModel.set(self.desks, name, to: model)
            if self.persist() { self.sessions[name]?.desk = self.desks[i] }
        }
        NotificationCenter.default.addObserver(forName: .coldfallMemoryHealChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let m = n.object as? [String: Bool] else { return }
            if let v = m["sleep"] { self.ui.memorySleep = v }
            if let v = m["leftovers"] { self.ui.memoryLeftovers = v }
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallSetupCheckChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.setup.on = on
            if !on { self.ui.setup.findings = []; self.notifier.clear(id: "setup") }
            self.ui.save()
            // Turned on: look now rather than in ten minutes.
            if on { self.checkSetup(force: true) }
        }
        NotificationCenter.default.addObserver(forName: .coldfallWatchPRsChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.watchPRs = on
            if !on { self.prAlerts = []; self.prBannered = [:]; self.ui.prDismissed = [:] }
            self.ui.save()
            // Turned on: look now rather than in five minutes.
            if on { self.checkPullRequests(force: true) }
        }
        NotificationCenter.default.addObserver(forName: .coldfallDeskStarted, object: nil, queue: .main) { [weak self] n in
            if let s = n.object as? DeskSession { self?.stampAgent(s) }
        }
        NotificationCenter.default.addObserver(forName: .coldfallPushChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.pushOn = on
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallAssistantChanged, object: nil, queue: .main) { [weak self] n in
            guard let self, let c = n.object as? (on: Bool, key: String, name: String) else { return }
            self.ui.assistantOn = c.on; self.ui.assistantKey = c.key; self.ui.assistantName = Assistant.cleanName(c.name)
            self.ui.save()
            self.applyAssistant()
        }
        NotificationCenter.default.addObserver(forName: .coldfallDripChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.dripOn = on
            self.ui.save()
            self.applyDrip()
        }
        NotificationCenter.default.addObserver(forName: .coldfallTerminalChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let t = n.object as? String else { return }
            self.ui.terminal = t
            Pane.wantsGhostty = t == "ghostty"
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallSleepChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let m = n.object as? Int else { return }
            self.ui.sleepIdleMinutes = m
            self.ui.save()
        }
        NotificationCenter.default.addObserver(forName: .coldfallKeepRunningChanged, object: nil, queue: .main) {
            [weak self] n in
            guard let self, let on = n.object as? Bool else { return }
            self.ui.keepDesksRunning = on
            DeskSession.keepGlobal = on
            self.ui.save()
        }
        sidebar.reviewed = Set(ui.reviewMessages)
        sidebar.onToggleReview = { [weak self] i in
            guard let self, self.desks.indices.contains(i) else { return }
            let n = self.desks[i].name
            if let k = self.ui.reviewMessages.firstIndex(of: n) { self.ui.reviewMessages.remove(at: k) }
            else { self.ui.reviewMessages.append(n) }
            self.ui.save()
            self.sidebar.reviewed = Set(self.ui.reviewMessages)
            self.refreshRail()
        }
        sidebar.onToggleAskResume = { [weak self] i in
            guard let self, self.desks.indices.contains(i) else { return }
            self.desks[i].alwaysResume.toggle()
            self.persist()
            self.refreshRail()
        }
        sidebar.onUnhideDesk = { [weak self] i in self?.unhideDesk(i) }
        sidebar.onStopDesk = { [weak self] i in self?.stopDesk(i) }
        sidebar.onRestartDesk = { [weak self] i in self?.restartDesk(i) }
        sidebar.onWrapUpDesk = { [weak self] i in self?.wrapUpDesk(i) }
        sidebar.onPeekDesk = { [weak self] i in self?.peekDesk(i) }
        sidebar.onMarkUnreadDesk = { [weak self] i in
            guard let self, self.desks.indices.contains(i) else { return }
            self.sessions[self.desks[i].name]?.markUnread()
        }
        sidebar.mode = CommandLine.arguments.contains("--all-desks") ? .all
            : (CommandLine.arguments.contains("--by-priority") ? .priority : deskListMode)
        sidebar.onNextMode = { [weak self] in if let self { self.setDeskList(self.deskListMode.next) } }
        sidebar.onNewDesk = { [weak self] in self?.newDeskFromWelcome() }
        sidebar.onWantGroups = { [weak self] in self?.setDeskList(.group) }
        // When a desk was last used: this run's visits, or its agent's
        // last finished turn as the statusline recorder left it.
        sidebar.lastUsedOf = { [weak self] name in
            let seen = self?.lastVisited[name]
            let said = DeskState.load(name).flatMap { $0.at > 0 ? Date(timeIntervalSince1970: $0.at) : nil }
            return [seen, said].compactMap { $0 }.max()
        }
        // An installed done hook is brought up to this version's script (it
        // now passes on why an agent is waiting). Never in a snapshot.
        if !CommandLine.arguments.contains("--snapshot") { DoneSignal.refreshScript(); EditGuard.refreshScript() }
        peek.onGo = { [weak self] d in
            guard let self, let i = self.deskIndex(d) else { return }
            self.show(i)
        }
        sidebar.onMoveDesk = { [weak self] i, d in self?.moveDesk(i, to: d) }
        sidebar.onMoveGroup = { [weak self] g, b in self?.moveGroup(g, before: b) }
        sidebar.onSortDesks = { [weak self] in self?.sortDesks() }
        sidebar.onJumpToWaiting = { [weak self] n in self?.showDesk(named: n) }
        sidebar.onClearWaiting = { [weak self] in self?.clearWaiting() }

        // Set the appearance BEFORE showing: every semantic colour in the app
        // resolves off it, so flipping after the fact repaints everything.
        Theme.apply(to: window)
        for sl in slots { Theme.paint(sl.view, Theme.ui.sidebar) }
        Theme.paint(center, Theme.ui.sidebar)

        // `--snapshot <file.png>`: lay the window out, save a picture of it,
        // and quit — WITHOUT starting any desk process and without ever
        // putting a window on screen.
        //
        // This exists because the user runs their own agent sessions inside
        // this app, so relaunching it to check a UI change ends the very
        // conversation doing the checking. A separate copy that never starts a
        // desk and never shows a window can be looked at safely. Sample
        // statuses are filled in so every row state is visible at once.
        if let k = CommandLine.arguments.firstIndex(of: "--snapshot"),
           k + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[k + 1]
            // `--select <desk>`: show that desk instead of the startup one.
            let picked = CommandLine.arguments.firstIndex(of: "--select")
                .flatMap { $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil }
                .flatMap { n in desks.firstIndex { $0.name == n } }
            let i = picked ?? DeskConfig.startup(in: desks)
            if desks.indices.contains(i) {
                sidebar.select(i)
                tree.setRoot(desks[i].resolvedCwd)
                let d = desks[i]
                strip.setContext(d.name)
                snapDesk = d.name
            }
            // `--waiting`: the launch screen, the desk shown but not started.
            if CommandLine.arguments.contains("--waiting"), desks.indices.contains(i) {
                // `--restore a,b`: with the desks that were running offered back.
                let a = CommandLine.arguments
                if let k = a.firstIndex(of: "--restore"), k + 1 < a.count {
                    restoreOffer = a[k + 1].split(separator: ",").map(String.init)
                }
                showWaiting(i)
            }
            // `--terminal <file>`: that desk's terminal showing the file's
            // text, as captured from a real command. Nothing is started.
            if let k = CommandLine.arguments.firstIndex(of: "--terminal"), k + 1 < CommandLine.arguments.count,
               desks.indices.contains(i),
               let text = try? String(contentsOfFile: CommandLine.arguments[k + 1], encoding: .utf8) {
                let s = DeskSession(desk: desks[i])
                sessions[desks[i].name] = s
                host.addSubview(s.container)
                s.container.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    s.container.topAnchor.constraint(equalTo: host.topAnchor),
                    s.container.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                    s.container.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    s.container.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                ])
                s.panes.first?.terminal.feed(text: text.replacingOccurrences(of: "\n", with: "\r\n"))
                // `--beside <desk>`: with that desk next to it (not started).
                // Several, separated by commas, make a grid.
                if let b = CommandLine.arguments.firstIndex(of: "--beside"), b + 1 < CommandLine.arguments.count {
                    visible = s
                    slots[keySlot].session = s
                    for name in CommandLine.arguments[b + 1].split(separator: ",").map(String.init) {
                        guard let other = desks.first(where: { $0.name == name }), sessions[name] == nil,
                              other.name != desks[i].name, slots.count < DeskGrid.most else { continue }
                        let o = DeskSession(desk: other)
                        sessions[other.name] = o
                        mount(o, in: addSlot())
                        o.isVisible = true
                        o.panes.first?.terminal.feed(text: "> waiting for you\r\n")
                    }
                    syncPairFocus()
                    refreshTabs(sidebar.status)
                }
                // `--split`: with a shell pane beside it, to see the cards.
                if CommandLine.arguments.contains("--split") { s.addPaneForPicture() }
                // `--fix-demo "git status"`: that fix offered at the foot of the last pane.
                if let k = CommandLine.arguments.firstIndex(of: "--fix-demo"), k + 1 < CommandLine.arguments.count {
                    s.panes.last?.box.showFix(CommandLine.arguments[k + 1])
                }
                // `--helpers-demo`: made-up helpers on the pane, and their window to <out>-helpers.png.
                if CommandLine.arguments.contains("--helpers-demo") { s.setHelpers("2 helpers working", working: true) }
            }
            // `--open <file>`: that file in the reader.
            if let k = CommandLine.arguments.firstIndex(of: "--open"), k + 1 < CommandLine.arguments.count {
                openReader(URL(fileURLWithPath: CommandLine.arguments[k + 1]))
                // `--reader-edit`: that file in the reader's editor, with a change not saved.
                if CommandLine.arguments.contains("--reader-edit") { reader.editForPicture() }
            }
            // `--palette <query>` also renders the quick-open box with that
            // query typed in, to <out>-palette.png.
            let paletteQuery: String? = CommandLine.arguments.firstIndex(of: "--palette")
                .flatMap { $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil }
            var sample: [String: DeskStatus] = [:]
            let now = Date()
            for (n, d) in desks.enumerated() {
                switch n % 4 {
                case 0: sample[d.name] = DeskStatus(activity: .ready, lastOutput: now.addingTimeInterval(-120), running: true)
                case 1: sample[d.name] = DeskStatus(activity: .working, lastOutput: now, running: true, memory: "946 MB",
                                                    detail: "Tidy the invoice parser")
                case 2: sample[d.name] = DeskStatus(activity: .quiet, lastOutput: now.addingTimeInterval(-3600), running: true,
                                                    memory: "132 MB", news: 2)
                default: sample[d.name] = DeskStatus()
                }
            }
            // `--blocked <desk>`: that desk stopped on a question.
            if let k = CommandLine.arguments.firstIndex(of: "--blocked"), k + 1 < CommandLine.arguments.count {
                sample[CommandLine.arguments[k + 1]] = DeskStatus(activity: .blocked, lastOutput: now.addingTimeInterval(-300), running: true,
                                                                  detail: "wants to use Bash")
            }
            // `--remote-demo a,b,c`: those desks on another machine, the last one not answering.
            if let k = CommandLine.arguments.firstIndex(of: "--remote-demo"), k + 1 < CommandLine.arguments.count {
                let names = CommandLine.arguments[k + 1].split(separator: ",").map(String.init)
                for (n, name) in names.enumerated() {
                    var st = sample[name] ?? DeskStatus()
                    st.host = "minipc"
                    if n == names.count - 1 { st.unreachable = true; st.activity = .quiet; st.running = true; st.detail = nil }
                    sample[name] = st
                }
            }
            // `--update-demo <desk>`: that desk on an older agent build.
            if let k = CommandLine.arguments.firstIndex(of: "--update-demo"), k + 1 < CommandLine.arguments.count {
                let b = AgentBuild.Behind(running: "2.1.332", installed: "2.1.334")
                var st = sample[CommandLine.arguments[k + 1]] ?? DeskStatus()
                st.activity = .quiet; st.running = true; st.lastOutput = now.addingTimeInterval(-5400)
                st.update = b.note; st.updateTip = b.tip(agent: "Claude Code")
                sample[CommandLine.arguments[k + 1]] = st
            }
            // `--cutoff-demo <desk>`: that desk cut off from the home network (LocalNetwork).
            if let k = CommandLine.arguments.firstIndex(of: "--cutoff-demo"), k + 1 < CommandLine.arguments.count {
                var st = sample[CommandLine.arguments[k + 1]] ?? DeskStatus()
                st.activity = .quiet; st.running = true; st.lastOutput = now.addingTimeInterval(-1800)
                st.cutOff = true
                sample[CommandLine.arguments[k + 1]] = st
            }
            // `--wrap-demo a,b`: those desks with the "wrap up?" note (WrapNote).
            if let k = CommandLine.arguments.firstIndex(of: "--wrap-demo"), k + 1 < CommandLine.arguments.count {
                for n in CommandLine.arguments[k + 1].split(separator: ",").map(String.init) {
                    var st = sample[n] ?? DeskStatus()
                    st.activity = .quiet; st.running = true; st.lastOutput = now.addingTimeInterval(-1800); st.wrapUp = 9
                    sample[n] = st
                }
            }
            // `--wrapping-demo a,b`: the first wrapping up, the second done and stopped (WrapUp).
            if let k = CommandLine.arguments.firstIndex(of: "--wrapping-demo"), k + 1 < CommandLine.arguments.count {
                for (i, n) in CommandLine.arguments[k + 1].split(separator: ",").map(String.init).enumerated() {
                    var st = i == 0 ? sample[n] ?? DeskStatus() : DeskStatus(detail: WrapUp.done)
                    if i == 0 { st.activity = .working; st.running = true; st.lastOutput = now; st.showWrapping() }
                    sample[n] = st
                }
            }
            // `--asleep <desk>`: that desk put to sleep (the moon on its row).
            if let k = CommandLine.arguments.firstIndex(of: "--asleep"), k + 1 < CommandLine.arguments.count {
                sample[CommandLine.arguments[k + 1]] = DeskStatus(asleep: true)
            }
            // `--show-hidden`: the rail with its hidden desks listed.
            if CommandLine.arguments.contains("--show-hidden") {
                sidebar.showHidden = true
                sidebar.build(desks: desks)
                sidebar.revealHidden()
            }
            // `--live`: the rail with Keep Active Groups on Top, ordered by
            // the sample activity above.
            if CommandLine.arguments.contains("--live") {
                var waiting: [String: Date] = [:], used: [String: Date] = [:]
                for (n, st) in sample {
                    if case .ready = st.activity, let l = st.lastOutput { waiting[n] = l }
                    if let l = st.lastOutput { used[n] = l }
                }
                sidebar.liveOn = true
                sidebar.groupOrder = DeskOrder.liveGroups(desks, waiting: waiting, used: used)
                sidebar.build(desks: desks)
            }
            // `--pin <desk>`: that desk pinned to the top, for the picture only.
            if let k = CommandLine.arguments.firstIndex(of: "--pin"), k + 1 < CommandLine.arguments.count,
               let i = desks.firstIndex(where: { $0.name == CommandLine.arguments[k + 1] }) {
                desks[i].pinned = true
                sidebar.build(desks: desks)
            }
            sidebar.status = sample
            refreshTabs(sample)
            // `--memory-demo`: the meter, Needs You and the Memory window with
            // made-up readings shaped like 2026-11-30's (MacMemory.demo*).
            if CommandLine.arguments.contains("--memory-demo") {
                memoryDemo = true
                applyMacMemory(stats: MacMemory.demoStats, owners: MacMemory.demoOwners,
                               started: ["ideas": 5_100_000, "halcyon": 1_300_000])
            }
            meter.setCounts(DeskCounts.of(sample.values.filter(\.running).map(\.activity)))
            for (name, s) in sessions { s.setMark(Mark(sample[name] ?? DeskStatus())) }
            // `--offer <runtime>`: the rail offering a desk for that agent.
            // `--budget-demo`: the first desks near and over a made-up budget.
            if CommandLine.arguments.contains("--budget-demo") {
                let names = desks.filter { $0.runtime != "shell" }.map(\.name)
                var b: [String: DeskBudget.Status] = [:]
                if names.count > 0 { b[names[0]] = .over(spent: 62, budget: 50) }
                if names.count > 1 { b[names[1]] = .near(spent: 43, budget: 50) }
                sidebar.budgets = b
            }
            // `--agent-news`: the rail saying an agent updated, with made-up versions.
            if CommandLine.arguments.contains("--agent-news") {
                sidebar.agentNews = [AgentVersions.Change(runtime: "claude", from: "2.1.279", to: "2.1.280")]
            }
            if let k = CommandLine.arguments.firstIndex(of: "--offer"), k + 1 < CommandLine.arguments.count {
                sidebar.offers = [CommandLine.arguments[k + 1]]
            }
            // `--meter-demo`: the usage meter with made-up numbers.
            if CommandLine.arguments.contains("--meter-demo") {
                meter.showDemo(summary: "claude wk 72%→sat 11 am · 5h 18%     codex wk 12%→mon 8 pm · 5h 2% (3h ago)     docs Opus·medium  ctx 14%  $12.40",
                               hint: "claude: at this pace you run out Fri 7 pm, 14h before the week resets.")
            }
            // `--toggle-tree`: flip Tree on Top once after launch, the way cmd-T
            // does, without saving the setting.
            if CommandLine.arguments.contains("--toggle-tree") {
                ui.treeOnTop.toggle()
                applyRailOrder()
                window.contentView?.layoutSubtreeIfNeeded()
                fitRail()
            }
            // `--update-available <version>`: the title strip's release link.
            if let k = CommandLine.arguments.firstIndex(of: "--update-available"), k + 1 < CommandLine.arguments.count {
                strip.setUpdate(CommandLine.arguments[k + 1])
            }
            window.setContentSize(NSSize(width: 1180, height: 780))
            window.contentView?.layoutSubtreeIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let v = self?.window.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                v.cacheDisplay(in: v.bounds, to: rep)
                if let me = self, ProcessInfo.processInfo.environment["COLDFALL_SNAPSHOT_DEBUG"] != nil {
                    let clip = me.deskScroll.contentView
                    let rows = me.sidebar.subviews.compactMap { $0 as? DeskRow }.prefix(2).map { "\($0.frame)" }
                    let lines = [
                        "deskScroll.frame \(me.deskScroll.frame)",
                        "clip.bounds      \(clip.bounds)",
                        "sidebar.frame    \(me.sidebar.frame)",
                        "rows             \(rows)",
                        "tree.frame       \(me.tree.frame)  railOrder=\(me.rail.arrangedSubviews.map { $0 === me.tree ? "tree" : "desks" })",
                        "state            hidden=\(me.deskScroll.isHidden) alpha=\(me.deskScroll.alphaValue) doc=\(me.deskScroll.documentView === me.sidebar) sidebarSuper=\(String(describing: me.sidebar.superview.map { type(of: $0) })) sidebarHidden=\(me.sidebar.isHidden) layer=\(me.deskScroll.wantsLayer) clipLayerBG=\(String(describing: me.deskScroll.contentView.layer?.backgroundColor)) subviews=\(me.sidebar.subviews.count) inWindow=\(me.deskScroll.window != nil)",
                    ]
                    FileHandle.standardError.write((lines.joined(separator: "\n") + "\n").data(using: .utf8)!)
                    // The desk list on its own, to tell a drawing fault in it
                    // from one in how the whole window is captured.
                    let sb = me.sidebar
                    if let srep2 = sb.bitmapImageRepForCachingDisplay(in: sb.bounds) {
                        sb.cacheDisplay(in: sb.bounds, to: srep2)
                        try? srep2.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-sidebar.png"))
                    }
                    // On macOS 26 a scroll view at the top of the window gets a
                    // blurred edge layer that cacheDisplay can't draw, which is why
                    // the desks-on-top picture comes out blank; the list itself draws.
                    let ds = me.deskScroll
                    if let drep = ds.bitmapImageRepForCachingDisplay(in: ds.bounds) {
                        ds.cacheDisplay(in: ds.bounds, to: drep)
                        try? drep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-desks.png"))
                    }
                }
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: out))
                }
                // `--drip`: Drip in each mood, in a stand-in notch, to <out>-drip.png.
                if CommandLine.arguments.contains("--drip") {
                    guard let png = DripView.sheet().representation(using: .png, properties: [:]) else { exit(1) }
                    // And the cards down, with made-up desks, to <out>-dripcards.png.
                    let ask = Prompt(question: "Do you want to run this command?", context: ["git push origin retry-fix"],
                                     options: [.init(key: "1", label: "Yes"), .init(key: "2", label: "Yes, and don't ask again for git push commands"), .init(key: "3", label: "No")])
                    let hand = DripCards.deal(needs: [.init(desk: "docs", what: "", options: ask.options, since: nil, prompt: ask),
                                                      .init(desk: "hub", what: "Call the plumber before noon.", options: [], since: nil, kind: .reminder)],
                                              finished: [("api", "Retry fix and its tests")],
                                              busy: [.init(desk: "review", doing: "Reading the billing changes", model: nil, helpers: 0, since: nil),
                                                     .init(desk: "site", doing: "Building", model: nil, helpers: 0, since: nil)])
                    guard let cards = DripView.sheet(cards: hand).representation(using: .png, properties: [:]),
                          (try? cards.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-dripcards.png"))) != nil else { exit(1) }
                    do { try png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-drip.png")) } catch { exit(1) }
                    exit(0)
                }
                // `--update-prompt a,b`: the update window with those desks held, to <out>-update.png.
                if let k = CommandLine.arguments.firstIndex(of: "--update-prompt"), k + 1 < CommandLine.arguments.count {
                    let names = CommandLine.arguments[k + 1].split(separator: ",").map(String.init)
                    SelfUpdate.runningDesks = { [] }; SelfUpdate.heldDesks = { (names, names) }
                    guard let v = UpdateWindow(root: "/srv/demo/coldfall").window?.contentView else { exit(1) }
                    // Its window draws the background; a picture of the view has none.
                    v.wantsLayer = true; v.layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
                    v.layoutSubtreeIfNeeded()
                    guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                    v.cacheDisplay(in: v.bounds, to: r)
                    guard let png = r.representation(using: .png, properties: [:]),
                          (try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-update.png"))) != nil else { exit(1) }
                    exit(0)
                }
                // `--assistant-demo`: asking the yeti, thinking and answered, to <out>-assistant.png.
                if CommandLine.arguments.contains("--assistant-demo") {
                    var pics: [NSBitmapImageRep] = []
                    for asking in [true, false] {
                        let v = AssistantPanel().demo(asking: asking)
                        guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                        v.cacheDisplay(in: v.bounds, to: r); pics.append(r)
                    }
                    let size = NSSize(width: 560, height: pics.reduce(20) { $0 + $1.size.height + 20 })
                    let all = NSImage(size: size, flipped: true) { b in
                        NSColor(calibratedRed: 0.80, green: 0.45, blue: 0.36, alpha: 1).setFill(); b.fill()
                        var y: CGFloat = 20
                        for p in pics { p.draw(in: NSRect(x: 20, y: y, width: p.size.width, height: p.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil); y += p.size.height + 20 }
                        return true
                    }
                    guard let t = all.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]),
                          (try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-assistant.png"))) != nil else { exit(1) }
                    exit(0)
                }
                // `--activity-demo`: the Activity panel with made-up desks, to <out>-activity.png.
                if CommandLine.arguments.contains("--activity-demo") {
                    let now = Date().timeIntervalSince1970
                    let lim = [
                        VendorLimits(vendor: "claude", weekPct: 49, weekResetsAt: now + 3.2 * 86_400, fiveHourPct: 70, fiveHourResetsAt: now + 2 * 3600 + 40 * 60, at: now),
                        VendorLimits(vendor: "antigravity", weekPct: 9, weekResetsAt: now + 1.5 * 86_400, fiveHourPct: 83, fiveHourResetsAt: now + 3 * 3600, at: now - 60),
                    ]
                    let av = ActivityView(frame: NSRect(x: 0, y: 0, width: 360, height: 1300))
                    av.update(
                        needs: [.init(desk: "api", what: "Do you want to run this command?\ngit push origin retry-fix",
                                      options: [.init(key: "1", label: "Yes"), .init(key: "2", label: "Yes, and don't ask again for git push"),
                                                .init(key: "3", label: "No, and tell Claude what to do differently")], since: now - 20),
                                .init(desk: MemoryWindow.card, what: "The Mac is low on memory. docs is the biggest, at 3.1 GB.", options: [], since: nil,
                                      isDesk: false, kind: .memory),
                                .init(desk: "hub", what: "Call the plumber before noon. Reply to Sam about Saturday.", options: [], since: now - 1500, kind: .reminder),
                                .init(desk: "docs", what: "docs stayed open: the full test runs until 12:50", options: [], since: now - 300, kind: .stayedOpen)],
                        busy: [.init(desk: "docs", doing: "Editing guides/rate-limits.md", model: "Sonnet 5.5", helpers: 0, since: now - 4),
                               .init(desk: "review", doing: "Running the test suite", model: "Opus 5.5", helpers: 2, since: now - 12)],
                        helpers: [Helpers.Helper(id: "h1", kind: "review · general-purpose", task: "Find every caller of the old client",
                                                 steps: ["Grep · LegacyClient(", "Three callers left: users, billing, export."], lastAt: now - 6, finished: false)],
                        limits: lim, now: now)
                    av.layoutSubtreeIfNeeded()
                    guard let r = av.bitmapImageRepForCachingDisplay(in: av.bounds) else { exit(1) }
                    av.cacheDisplay(in: av.bounds, to: r)
                    guard let png = r.representation(using: .png, properties: [:]),
                          (try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-activity.png"))) != nil else { exit(1) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--helpers-demo") {
                    let hw = HelpersWindow(desk: "api")
                    let now = Date().timeIntervalSince1970
                    hw.update([
                        Helpers.Helper(id: "a1", kind: "web-fetch", task: "Read the rate-limit docs", steps: [
                            "WebFetch · https://example.com/docs/rate-limits", "The limit is per key, 60 requests a minute."],
                            lastAt: now - 4, finished: false),
                        Helpers.Helper(id: "b2", kind: "general-purpose", task: "Find every caller of the old client", steps: [
                            "Grep · LegacyClient(", "Read · /srv/demo/api/routes/users.ts", "Read · /srv/demo/api/routes/billing.ts",
                            "Bash · git log --oneline -5 -- routes/", "Three callers left: users, billing, export."],
                            lastAt: now - 20, finished: false),
                        Helpers.Helper(id: "c3", kind: "code-reviewer", task: "Review the retry change", steps: [
                            "Read · /srv/demo/api/lib/retry.ts", "Handed its report back"], lastAt: now - 400, finished: true),
                    ], now: now)
                    guard let hv = hw.window?.contentView else { exit(1) }
                    hv.wantsLayer = true
                    hv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        hv.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                    }
                    hv.layoutSubtreeIfNeeded()
                    guard let hr = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) else { exit(1) }
                    hv.cacheDisplay(in: hv.bounds, to: hr)
                    guard let png = hr.representation(using: .png, properties: [:]),
                          (try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-helpers.png"))) != nil else { exit(1) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--prompt-helper") {
                    let helper = PromptHelper()
                    guard let hv = helper.window?.contentView else { exit(1) }
                    hv.wantsLayer = true
                    hv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        hv.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                    }
                    hv.layoutSubtreeIfNeeded()
                    guard let hr = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) else { exit(1) }
                    hv.cacheDisplay(in: hv.bounds, to: hr)
                    do {
                        guard let png = hr.representation(using: .png, properties: [:]) else { exit(1) }
                        try png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-prompt.png"))
                    } catch { exit(1) }
                    exit(0)
                }
                // `--inventory <desk>`: that desk's "What This Desk Has", to
                // <out>-inventory.png.
                if let k = CommandLine.arguments.firstIndex(of: "--inventory"), k + 1 < CommandLine.arguments.count,
                   let d = self?.desks.first(where: { $0.name == CommandLine.arguments[k + 1] }) {
                    // COLDFALL_DEMO_HOME: read a made-up home folder, for pictures.
                    let home = ProcessInfo.processInfo.environment["COLDFALL_DEMO_HOME"] ?? NSHomeDirectory()
                    let inv = Inventory.of(d, home: home)
                    let iw = InventoryWindow(desk: d, inventory: inv, changes: InventorySeen.load(d.name).map { inv.changes(since: $0) })
                    guard let iv = iw.window?.contentView else { exit(1) }
                    iv.wantsLayer = true
                    iv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        iv.layer?.backgroundColor = Theme.ui.editor.cgColor
                    }
                    iv.layoutSubtreeIfNeeded()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        _ = iw
                        guard let irep = iv.bitmapImageRepForCachingDisplay(in: iv.bounds) else { exit(1) }
                        iv.cacheDisplay(in: iv.bounds, to: irep)
                        if let png = irep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-inventory.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--usage`: the usage window, to <out>-usage.png. It scans
                // in the background, so this waits longer than the others.
                if let k = CommandLine.arguments.firstIndex(of: "--usage") {
                    let mw = MeterPanel()
                    // `--usage where` picks a tab; the default is the first.
                    if k + 1 < CommandLine.arguments.count,
                       let t = MeterPanel.Tab.named(CommandLine.arguments[k + 1]) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { mw.show(t) }
                    }
                    guard let mv = mw.content ?? mw.window?.contentView else { exit(1) }
                    mv.wantsLayer = true
                    mv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        mv.layer?.backgroundColor = Theme.ui.editor.cgColor
                    }
                    // A real week can take longer than a few seconds to read: wait for the
                    // scan (up to a minute) rather than shooting "Scanning…".
                    func shoot(_ tries: Int) {
                        if !mw.isScanned, tries > 0 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { shoot(tries - 1) }
                            return
                        }
                        _ = mw
                        mv.layoutSubtreeIfNeeded()
                        // Grow the window to the content's height, then shoot
                        // the whole thing: the tab strip lives outside the
                        // scroll view, so a shot of the content alone loses it.
                        guard let win = mw.window, let rootView = win.contentView else { exit(1) }
                        let h = mv.fittingSize.height + 60
                        win.setContentSize(NSSize(width: win.contentView?.bounds.width ?? 820, height: h))
                        rootView.layoutSubtreeIfNeeded()
                        let shot = rootView
                        guard let mrep = shot.bitmapImageRepForCachingDisplay(in: shot.bounds) else { exit(1) }
                        shot.cacheDisplay(in: shot.bounds, to: mrep)
                        if let png = mrep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-usage.png"))
                        }
                        exit(0)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6) { shoot(60) }
                    return
                }
                // `--welcome [none|builder|multi|one|local|unused|chat]`: the
                // Welcome screen, to <out>-welcome.png, from this Mac's check-up
                // or a made-up one (`none`: a Mac with no agent tool).
                // `--welcome-step 2` draws its second step, the first desk.
                if let k = CommandLine.arguments.firstIndex(of: "--welcome") {
                    let a = CommandLine.arguments
                    let which = k + 1 < a.count ? a[k + 1] : ""
                    WelcomeWindow.pretendNothingInstalled = which == "none"
                    let demos: [String: Checkup.Profile] = ["builder": .agentBuilder, "multi": .multiTool, "one": .oneTool,
                                                            "local": .local, "unused": .installedUnused, "chat": .chatOnly]
                    WelcomeWindow.demo = demos[which]
                    if let s = a.firstIndex(of: "--welcome-step"), s + 1 < a.count, let n = Int(a[s + 1]) { WelcomeWindow.startStep = n }
                    let ww = WelcomeWindow(projectDir: "/tmp")
                    guard let wv = ww.window?.contentView else { exit(1) }
                    wv.wantsLayer = true
                    wv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        wv.layer?.backgroundColor = Theme.ui.editor.cgColor
                    }
                    wv.layoutSubtreeIfNeeded()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        _ = ww
                        // At 2x: a window that never reaches a screen draws at
                        // 1x, which is blurry on the page it ends up on.
                        guard let wrep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                pixelsWide: Int(wv.bounds.width * 2), pixelsHigh: Int(wv.bounds.height * 2),
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
                        wrep.size = wv.bounds.size
                        wv.cacheDisplay(in: wv.bounds, to: wrep)
                        if let png = wrep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-welcome.png"))
                        }
                        // `--welcome-create`: then press Create, as it stands, and
                        // write desks.toml. Only ever in a throwaway HOME.
                        if a.contains("--welcome-create") { ww.createAsShown() }
                        exit(0)
                    }
                    return
                }
                // `--mail <desk> <runtime>`: agent mail from that desk, showing
                // its thread with that runtime, to <out>-mail.png.
                if let k = CommandLine.arguments.firstIndex(of: "--mail"), k + 2 < CommandLine.arguments.count,
                   let me = self, let d = me.desks.first(where: { $0.name == CommandLine.arguments[k + 1] }) {
                    let mp = MailboxPanel(cwd: d.resolvedCwd, from: d.name)
                    mp.showThread(with: CommandLine.arguments[k + 2])
                    guard let mv = mp.window?.contentView else { exit(1) }
                    mv.wantsLayer = true
                    mv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        mv.layer?.backgroundColor = Theme.ui.editor.cgColor
                    }
                    mv.layoutSubtreeIfNeeded()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        _ = mp
                        guard let mrep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                pixelsWide: Int(mv.bounds.width * 2), pixelsHigh: Int(mv.bounds.height * 2),
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
                        mrep.size = mv.bounds.size
                        mv.cacheDisplay(in: mv.bounds, to: mrep)
                        try? mrep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-mail.png"))
                        exit(0)
                    }
                    return
                }
                // `--mcp <desk>`: that desk's MCP Servers chooser, to
                // <out>-mcp.png.
                if let k = CommandLine.arguments.firstIndex(of: "--mcp"), k + 1 < CommandLine.arguments.count,
                   let me = self, let d = me.desks.first(where: { $0.name == CommandLine.arguments[k + 1] }) {
                    let (a, _) = me.mcpAlert(for: d, servers: McpTrim.servers(for: d))
                    a.layout()
                    guard let av = a.window.contentView else { exit(1) }
                    av.wantsLayer = true
                    av.effectiveAppearance.performAsCurrentDrawingAppearance {
                        av.layer?.backgroundColor = Theme.ui.editor.cgColor
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard let arep = av.bitmapImageRepForCachingDisplay(in: av.bounds) else { exit(1) }
                        av.cacheDisplay(in: av.bounds, to: arep)
                        try? arep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-mcp.png"))
                        exit(0)
                    }
                    return
                }
                // `--settings <tab>`: the Settings window on that tab, to
                // <out>-settings.png. Never saved, never shown.
                // `--peek` (with `--terminal <file>`): that desk peeked at,
                // to shot-peek.png.
                if CommandLine.arguments.contains("--peek"), let me = self, me.desks.indices.contains(i),
                   let s = me.sessions[me.desks[i].name] {
                    me.peek.open(over: me.window, desk: me.desks[i].name, session: s)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        guard let pv = me.peek.contentView,
                              let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(1) }
                        pv.cacheDisplay(in: pv.bounds, to: prep)
                        if let png = prep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-peek.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--memory-demo`: plus the Memory window, to shot-memory.png.
                if CommandLine.arguments.contains("--memory-demo"), let me = self, !CommandLine.arguments.contains("--feed") {
                    me.healLog = ["put golf to sleep (310 MB)."]
                    me.openMemory()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard let pv = me.memoryWindow.contentView,
                              let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(1) }
                        pv.cacheDisplay(in: pv.bounds, to: prep)
                        if let png = prep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-memory.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--schedules`: the Schedules window with made-up ones, to
                // shot-schedules.png.
                if CommandLine.arguments.contains("--schedules"), let me = self {
                    let now = Date().timeIntervalSince1970
                    me.schedules.show([
                        Schedule(name: "Morning plan", desk: "home", prompt: "Plan today from the notes in this folder.", at: "09:00",
                                 days: ["mon", "tue", "wed", "thu", "fri"], skipOverWeekPct: 80),
                        Schedule(name: "Review new commits", desk: "review", prompt: "Review what changed on main since yesterday and list anything risky.",
                                 at: "17:30", precheck: "git log --since=yesterday --oneline | grep -q ."),
                        Schedule(name: "Weekly tidy", desk: "docs", prompt: "Check the help pages against the changelog.", at: "10:00", days: ["mon"], enabled: false),
                    ], runs: [Schedule.Run(name: "Morning plan", at: now - 20_000, outcome: .sent),
                              Schedule.Run(name: "Review new commits", at: now - 70_000, outcome: .skippedPrecheck)],
                    desks: me.desks.map(\.name), size: NSSize(width: 700, height: 470))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard let pv = me.schedules.contentView,
                              let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(1) }
                        pv.cacheDisplay(in: pv.bounds, to: prep)
                        if let png = prep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-schedules.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--conversations`: the Conversations window with made-up ones,
                // to shot-conversations.png.
                if CommandLine.arguments.contains("--conversations"), let me = self, me.desks.indices.contains(i) {
                    let d = me.desks[i]
                    let t = Date()
                    func c(_ v: String, _ id: String, _ ago: Double, _ kb: Int, _ title: String?, _ p: String) -> Transcripts.Conversation {
                        Transcripts.Conversation(vendor: v, id: id, path: "", folder: "/srv/demo/acme-app",
                                                 modified: t.addingTimeInterval(-ago), bytes: kb * 1024, title: title, firstPrompt: p)
                    }
                    me.transcripts.show(desk: d.name, folder: "/srv/demo/acme-app", [
                        c("claude", "aaaa-1111", 1800, 2300, d.name, "Move the cart totals into their own file"),
                        c("codex", "cccc-3333", 9000, 410, nil, "Review the cart change and say what you'd test"),
                        c("claude", "bbbb-2222", 90000, 5200, nil, "Write the release notes for the spring release"),
                        c("claude", "dddd-4444", 400000, 880, "checkout", "Why does the receipt round per item?"),
                    ], size: NSSize(width: 720, height: 430))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard let pv = me.transcripts.contentView,
                              let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(1) }
                        pv.cacheDisplay(in: pv.bounds, to: prep)
                        if let png = prep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-conversations.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--changes`: the Changes window with a made-up diff and one
                // comment waiting, to shot-changes.png.
                if CommandLine.arguments.contains("--changes"), let me = self, me.desks.indices.contains(i) {
                    let d = me.desks[i]
                    let files = [Changes.File(path: "Sources/Parser/Invoice.swift", status: "M"),
                                 Changes.File(path: "Sources/Parser/Totals.swift", status: "M"),
                                 Changes.File(path: "Tests/InvoiceTests.swift", status: "A"),
                                 Changes.File(path: "notes/todo.txt", status: "?")]
                    let lines = Changes.parseDiff("""
                    diff --git a/Sources/Parser/Invoice.swift b/Sources/Parser/Invoice.swift
                    --- a/Sources/Parser/Invoice.swift
                    +++ b/Sources/Parser/Invoice.swift
                    @@ -41,7 +41,9 @@ func parse(_ text: String) -> Invoice? {
                         let rows = text.split(separator: ",")
                    -    guard rows.count > 1 else { return nil }
                    +    guard rows.count > 1 else {
                    +        return Invoice.empty
                    +    }
                         let header = rows[0]
                    -    let total = Double(rows.last!)
                    +    let total = Decimal(string: String(rows.last ?? ""))
                         return Invoice(header: String(header), total: total)
                     }
                    """)
                    me.changes.show(desk: d.name, folder: "/srv/demo/work", files: files, lines: lines,
                                    comments: [Changes.Comment(file: "Sources/Parser/Invoice.swift", line: 45, quote: "return Invoice.empty",
                                                               text: "An empty file should still be nil.")],
                                    size: NSSize(width: 940, height: 520),
                                    pr: PullRequest.parse(#"{"number":12,"title":"Cart totals","state":"OPEN","isDraft":false,"url":"https://example.com","reviewDecision":"","statusCheckRollup":[{"name":"build","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"test","status":"COMPLETED","conclusion":"FAILURE"}]}"#))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard let pv = me.changes.contentView,
                              let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(1) }
                        pv.cacheDisplay(in: pv.bounds, to: prep)
                        if let png = prep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-changes.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--feed` (with `--terminal <file>`): Needs You showing that
                // desk's question as read from the file, to shot-feed.png.
                if CommandLine.arguments.contains("--feed"), let me = self, me.desks.indices.contains(i),
                   let s = me.sessions[me.desks[i].name] {
                    let d = me.desks[i]
                    let screen = s.screenText(lines: 60)
                    var list = [FeedPanel.Item(desk: d.name, runtime: d.runtime, icon: d.icon, reason: "wants to use Bash",
                                               prompt: Prompt.parse(screen: screen),
                                               tail: screen.split(separator: "\n", omittingEmptySubsequences: true).suffix(10).joined(separator: "\n"))]
                    if let o = me.desks.first(where: { $0.name != d.name && $0.runtime != "shell" }) {
                        // `--feed-unread`: as if that desk's agent had updated past
                        // the last version choices were read on.
                        let made = CommandLine.arguments.contains("--feed-unread")
                            ? PromptCheck.Stamp(runtime: o.runtime, version: "9.9.2") : nil
                        list.append(FeedPanel.Item(desk: o.name, runtime: o.runtime, icon: o.icon, reason: "asked a question",
                                                   prompt: nil, tail: "Which of these should I keep?\n  the old parser, or the new one",
                                                   unread: PromptCheck.unread(made, read: [o.runtime: "9.9.1"])))
                    }
                    // `--feed-notice`: plus a made-up notice from the last agent desk (coldfall-cli notify).
                    if CommandLine.arguments.contains("--feed-notice"), let o = me.desks.last(where: { $0.runtime != "shell" }) {
                        list.append(FeedPanel.Item(desk: o.name, runtime: o.runtime, icon: o.icon, reason: "left you a reminder",
                                                   prompt: nil, tail: "Chrome is asking to allow remote debugging. Click Allow in the "
                                                   + "Chrome window on the Mac, then I'll carry on with the price check.",
                                                   unread: "It stays until you dismiss it or a day passes, even if the desk is stopped.", notice: true))
                    }
                    // `--feed-pr`: plus a made-up pull request with a failing check, from the first agent desk.
                    if CommandLine.arguments.contains("--feed-pr"), let o = me.desks.first(where: { $0.runtime != "shell" }),
                       let p = PullRequest.parse(#"{"number":12,"title":"Cart totals round once, at the end","state":"OPEN","isDraft":false,"url":"https://example.com/pr/12","reviewDecision":"CHANGES_REQUESTED","headRefOid":"abc123","statusCheckRollup":[{"name":"build","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"test (macOS)","status":"COMPLETED","conclusion":"FAILURE"}]}"#),
                       let a = PRWatch.alert(desk: o.name, pr: p) {
                        list.append(FeedPanel.Item(desk: o.name, runtime: o.runtime, icon: o.icon, reason: a.headline,
                                                   prompt: nil, tail: a.detail, unread: "", pr: a))
                    }
                    // `--feed-setup`: plus what a made-up Claude setup check found.
                    if CommandLine.arguments.contains("--feed-setup") {
                        var st = SetupCheck.State()
                        st.on = true
                        st.findings = SetupCheck.demo
                        me.ui.setup = st
                        list = me.setupCard() + list
                    }
                    // `--feed-agent`: plus a made-up agent file with no desk yet.
                    if CommandLine.arguments.contains("--feed-agent") {
                        me.newAgents = [NewAgents.Found(folder: "/srv/demo", file: ".claude/agents/garden-planner.md",
                                                        agent: DiscoveredAgent(name: "garden-planner", runtime: "claude",
                                                                               description: "Plans the beds, keeps the planting calendar, and says what to do this week.",
                                                                               model: nil, path: "/srv/demo/.claude/agents/garden-planner.md", isProjectLevel: true))]
                        list = me.newAgentCards() + list
                    }
                    // `--feed-relay`: plus a made-up message from one desk to another, held for review.
                    if CommandLine.arguments.contains("--feed-relay"), me.desks.count >= 2 {
                        let a = me.desks[0].name, b = me.desks[1].name
                        let d = me.desks[1]
                        list.insert(FeedPanel.Item(desk: b, runtime: d.runtime, icon: d.icon, reason: "has a message from \(a) to review",
                                                   prompt: nil, tail: "[from \(a)] Please renew the domain for another year and "
                                                   + "use the card on file. Tell me the total when it's done.", unread: "", relay: "demo"), at: 0)
                    }
                    // `--feed-sourcing`: plus a made-up Claude sourcing task and proposal.
                    if CommandLine.arguments.contains("--feed-sourcing") {
                        let o = me.desks.first(where: { $0.runtime != "shell" })
                        list.insert(FeedPanel.Item(desk: "demo/parser", runtime: "claude", icon: nil, reason: "has a task for your Claude: #7",
                                                   prompt: nil, tail: "Add tests for the parser\n\nparser.py has none. Cover dates, empty lines and the two header styles.",
                                                   unread: "", sourcing: .init(key: "demo/parser#7", buttons: ["Take It…", "Open Task", "Not for Me"])), at: 0)
                        list.insert(FeedPanel.Item(desk: o?.name ?? "docs", runtime: o?.runtime ?? "claude", icon: o?.icon,
                                                   reason: "has a proposal from a-friend for task #3", prompt: nil,
                                                   tail: "README: a section on setup\n\nPull request #12 in demo/site. It lands only if you merge it.",
                                                   unread: "", sourcing: .init(key: "demo/site!12", buttons: ["Open Proposal", "Merge…", "Not Now"])), at: 1)
                    }
                    // `--memory-demo`: plus the Mac-memory card, first, as it would be.
                    if CommandLine.arguments.contains("--memory-demo") { list = me.memoryCard() + list }
                    // `--connector`: plus what the Connector at CONNECTOR_SOCKET has
                    // waiting (point it at connector-fixture, never a real one).
                    var family: [Connector.Item] = []
                    if CommandLine.arguments.contains("--connector") {
                        me.connector.loadNow()
                        family = me.connector.items
                    }
                    me.feed.show(list, family: family, size: NSSize(width: 620, height: family.isEmpty ? 500 : 1300))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard let pv = me.feed.contentView,
                              let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(1) }
                        pv.cacheDisplay(in: pv.bounds, to: prep)
                        if let png = prep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-feed.png"))
                        }
                        exit(0)
                    }
                    return
                }
                // `--quit-prompt a,b`: the question quitting asks with those
                // desks held, to shot-quit.png. An alert can't be caught in a
                // window snapshot, so its own window is drawn.
                // `--stop-prompt <desk>`: the same for the question stopping one asks, to shot-stop.png.
                let shows = ["--quit-prompt", "--stop-prompt"].compactMap { f in
                    CommandLine.arguments.firstIndex(of: f).flatMap { $0 + 1 < CommandLine.arguments.count ? (f, CommandLine.arguments[$0 + 1]) : nil } }.first
                if let (flag, who) = shows, let me = self {
                    let stops = flag == "--stop-prompt"
                    let made = ConversationInfo(path: "", tokens: 420_000, lastUsed: Date())
                    let alert = stops ? me.stopAlert(me.desks.first { $0.name == who } ?? me.desks[0], resumes: true, convo: made).alert
                        : me.quitAlert(who.split(separator: ",").map(String.init))
                    alert.layout()
                    guard let av = alert.window.contentView else { exit(1) }
                    av.wantsLayer = true
                    av.effectiveAppearance.performAsCurrentDrawingAppearance {
                        av.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                    }
                    av.layoutSubtreeIfNeeded()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        _ = alert
                        guard let qrep = av.bitmapImageRepForCachingDisplay(in: av.bounds) else { exit(1) }
                        av.cacheDisplay(in: av.bounds, to: qrep)
                        if let png = qrep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + (stops ? "-stop.png" : "-quit.png")))
                        }
                        exit(0)
                    }
                    return
                }
                if let k = CommandLine.arguments.firstIndex(of: "--settings"), k + 1 < CommandLine.arguments.count {
                    let sw = SettingsWindow(projectDir: NSHomeDirectory())
                    // An unknown tab name threw inside AppKit and crashed the
                    // snapshot; look it up first and stay on the first tab.
                    let want = CommandLine.arguments[k + 1]
                    if let item = sw.tabs?.tabViewItems.first(where: { ($0.identifier as? String) == want }) {
                        sw.tabs?.selectTabViewItem(item)
                    }
                    guard let sv = sw.window?.contentView else { exit(1) }
                    // Offscreen, nothing draws the window's own background,
                    // and light label text vanishes on the blank white.
                    sv.wantsLayer = true
                    sv.effectiveAppearance.performAsCurrentDrawingAppearance {
                        sv.layer?.backgroundColor = Theme.ui.editor.cgColor
                    }
                    sv.layoutSubtreeIfNeeded()
                    // `--settings-at "ssh hosts"`: scroll the tab so that
                    // heading is at the top, for what sits below the fold.
                    if let a = CommandLine.arguments.firstIndex(of: "--settings-at"), a + 1 < CommandLine.arguments.count {
                        let want = CommandLine.arguments[a + 1].lowercased()
                        func find(_ v: NSView) -> NSTextField? {
                            if let t = v as? NSTextField, t.stringValue.lowercased() == want { return t }
                            for c in v.subviews { if let hit = find(c) { return hit } }
                            return nil
                        }
                        if let tab = sw.tabs?.selectedTabViewItem?.view, let label = find(tab),
                           let scroll = label.enclosingScrollView, let doc = scroll.documentView {
                            let r = label.convert(label.bounds, to: doc)
                            let top = doc.isFlipped ? r.minY - 12 : r.maxY + 12 - scroll.contentView.bounds.height
                            let most = max(0, doc.bounds.height - scroll.contentView.bounds.height)
                            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, top), most)))
                            scroll.reflectScrolledClipView(scroll.contentView)
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        _ = sw          // keep the window alive until it is drawn
                        guard let srep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) else { exit(1) }
                        sv.cacheDisplay(in: sv.bounds, to: srep)
                        if let png = srep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: (out as NSString).deletingPathExtension + "-settings.png"))
                        }
                        exit(0)
                    }
                    return
                }
                guard let q = paletteQuery, let me = self else { exit(0) }
                let root = me.desks.indices.contains(i) ? me.desks[i].resolvedCwd : NSHomeDirectory()
                // Commands are read from the menus, which a snapshot doesn't
                // otherwise install.
                if Commands.commandQuery(q) != nil { me.installMenu() }
                me.palette.open(over: me.window, desks: me.desks, root: root, query: q)
                // Give the background file index a moment to land.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    me.palette.setQueryForSnapshot(q)
                    guard let pv = me.palette.contentView,
                          let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { exit(0) }
                    pv.cacheDisplay(in: pv.bounds, to: prep)
                    if let png = prep.representation(using: .png, properties: [:]) {
                        let pout = (out as NSString).deletingPathExtension + "-palette.png"
                        try? png.write(to: URL(fileURLWithPath: pout))
                    }
                    exit(0)
                }
            }
            return
        }

        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installMenu()
        watchPaneClicks()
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
        watchSystemAppearance()
        watchDeskActivity()
        notifier.onOpen = { [weak self] d in
            guard let self, let i = self.deskIndex(d) else { return }
            self.show(i)
        }
        notifier.start()
        applyInbox()
        watchDeskMemory()
        watchMacMemory()
        watchHosts()
        watchLiveRail()
        watchDeskConfig()
        watchNewAgents()
        // The update sheet names what a relaunch is about to end. Only the
        // controller knows which desks have live processes.
        SelfUpdate.settleEdits = { [weak self] in self?.reader.settleEdits() ?? true }
        SelfUpdate.runningDesks = { [weak self] in
            // A held desk carries on through the relaunch, so it isn't named.
            (self?.sessions.filter { $0.value.started && !$0.value.isHeld }.map(\.key)) ?? []
        }
        SelfUpdate.heldDesks = { [weak self] in
            let h = (self?.sessions.values.filter { $0.started && $0.isHeld && $0.desk.host == nil } ?? []).map(\.desk)
            return (h.map(\.name), h.filter { $0.runtime != "shell" && ($0.resumesItself || $0.fresh != nil) }.map(\.name))
        }
        SelfUpdate.restartLater = { [weak self] names in
            self?.ui.restartAfterUpdate = names.isEmpty ? nil : LocalNetwork.Pending(desks: names, at: Date().timeIntervalSince1970)
            self?.ui.save()
        }
        // Desks still running in their holders from last time come straight
        // back; the ones that went with a restart of the Mac are offered.
        DeskSession.keepGlobal = ui.keepDesksRunning
        if !CommandLine.arguments.contains("--snapshot") { ExitLog.install() }
        // COLDFALL_TERMINAL overrides the setting for one run, for trying it.
        Pane.wantsGhostty = (ProcessInfo.processInfo.environment["COLDFALL_TERMINAL"] ?? ui.terminal) == "ghostty"
            && !CommandLine.arguments.contains("--snapshot")
        Pane.fixesOn = ui.fixCommands
        if ui.fixCommands, !CommandLine.arguments.contains("--snapshot") { Pane.installFixHook() }
        if !args.contains("--snapshot") {
            let heldNow = Set(Holder.held())
            for d in desks where heldNow.contains(d.name) { openRemotely(d.name, show: false) }
            restoreOffer = RestoreOffer.desks(wasRunning: ui.runningDesks, names: desks.map(\.name),
                                              hidden: Set(desks.filter(\.hidden).map(\.name)), runningNow: heldNow)
        }
        // The desk you were on, shown but not started: nothing runs until you
        // ask, so opening the app costs no memory and asks no questions.
        showWaiting(DeskConfig.startup(in: desks, last: ui.lastDesk))
        if !args.contains("--snapshot") { restoreDeskWindows() }
        if firstRun { showWelcome() }
        // A snapshot never talks to the network.
        if !CommandLine.arguments.contains("--snapshot") {
            updates.onChange = { [weak self] v in self?.strip.setUpdate(v) }
            updates.start(firstRun: firstRun)
        }
    }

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

    /// cmd-1..9 jumps between desks.
    func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        let upd = NSMenuItem(title: "Update Project Coldfall…", action: #selector(openUpdate), keyEquivalent: "u")
        upd.keyEquivalentModifierMask = [.command, .shift, .option]
        upd.target = self
        appMenu.addItem(upd)
        let prefs = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(prefs)
        let welcome = NSMenuItem(title: "Show Welcome", action: #selector(showWelcome), keyEquivalent: "")
        welcome.target = self
        appMenu.addItem(welcome)
        let news = NSMenuItem(title: "What's New", action: #selector(openChangelog), keyEquivalent: "")
        news.target = self
        appMenu.addItem(news)
        appMenu.addItem(.separator())
        // Removing Coldfall's files lives in Settings, General: it sat right
        // above Quit here, one slip of the pointer from it.
        appMenu.addItem(withTitle: "Quit Project Coldfall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // Without this menu, cmd-c/v/x/a are bound to nothing and no text field
        // in the app can be pasted into. AppKit does not supply it: the standard
        // editing actions travel the responder chain from MENU ITEMS, so an app
        // with no Edit menu has no clipboard at all.
        //
        // Every item targets nil so it goes to whoever is first responder — a
        // text view handles it itself, and anything else falls through to this
        // controller.
        let editItem = NSMenuItem(); main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        func edit(_ title: String, _ sel: Selector, _ key: String,
                  _ mods: NSEvent.ModifierFlags = [.command]) {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            it.keyEquivalentModifierMask = mods
            it.target = nil                      // responder chain, not this object
            editMenu.addItem(it)
        }
        // `undo:` is declared here (below) so #selector resolves it; `redo:` is
        // implemented only by NSTextView, so it has to be named as a string.
        edit("Undo", #selector(undo(_:)), "z")
        edit("Redo", NSSelectorFromString("redo:"), "z", [.command, .shift])
        editMenu.addItem(.separator())
        edit("Cut", #selector(NSText.cut(_:)), "x")
        edit("Copy", #selector(NSText.copy(_:)), "c")
        edit("Paste", #selector(NSText.paste(_:)), "v")
        edit("Select All", #selector(NSText.selectAll(_:)), "a")
        editMenu.addItem(.separator())
        let promptItem = NSMenuItem(title: "Write a Prompt…", action: #selector(openPromptHelper), keyEquivalent: "")
        promptItem.target = self
        editMenu.addItem(promptItem)
        editItem.submenu = editMenu

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        func add(_ m: NSMenu, _ t: String, _ sel: Selector, _ k: String, _ mods: NSEvent.ModifierFlags = [.command]) {
            let it = NSMenuItem(title: t, action: sel, keyEquivalent: k)
            it.keyEquivalentModifierMask = mods
            it.target = self
            m.addItem(it)
        }
        add(viewMenu, "Go to Desk or File…", #selector(openPalette), "p")
        add(viewMenu, "Run a Command…", #selector(openCommands), "p", [.command, .shift])
        viewMenu.addItem(.separator())
        add(viewMenu, "Show or Hide Rail", #selector(toggleRail), "b")
        add(viewMenu, "Show or Hide Reader", #selector(toggleReader), "b", [.command, .option])
        add(viewMenu, "Show Activity or Reader", #selector(toggleActivity), "a", [.command, .option])
        add(viewMenu, "Show or Hide Usage Meter", #selector(toggleMeter), "j")
        viewMenu.addItem(.separator())
        add(viewMenu, "Pop Out or Dock Reader", #selector(popOutOrDock), "")
        viewMenu.addItem(.separator())
        add(viewMenu, "Simple Window", #selector(toggleSimple), "")
        simpleItem = viewMenu.items.last
        simpleItem?.toolTip = "Just your desks and the one you're in: no tabs, explorer, reader or meter"
        simpleItem?.state = ui.simple ? .on : .off
        viewItem.submenu = viewMenu

        let deskItem = NSMenuItem(); main.addItem(deskItem)
        let deskMenu = NSMenu(title: "Desks")
        for (n, i) in DeskOrder.shortcuts(desks).enumerated() {
            let it = NSMenuItem(title: desks[i].name, action: #selector(jump(_:)), keyEquivalent: "\(n + 1)")
            it.tag = i; it.target = self
            deskMenu.addItem(it)
        }
        let waitingItem = NSMenuItem(title: "Go to Desk That Needs You", action: #selector(jumpToWaiting), keyEquivalent: "0")
        waitingItem.target = self
        deskMenu.addItem(waitingItem)
        let dfItem = NSMenuItem(title: "Not This One Yet", action: #selector(deferDesk), keyEquivalent: "u")
        dfItem.keyEquivalentModifierMask = [.command, .control]
        dfItem.target = self
        dfItem.toolTip = "Puts this desk at the back of the waiting queue, still marked, and goes to the next."
        deskMenu.addItem(dfItem)
        let bk = NSMenuItem(title: "Back", action: #selector(goBack), keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        bk.keyEquivalentModifierMask = [.command, .control]
        bk.target = self
        deskMenu.addItem(bk)
        let fw = NSMenuItem(title: "Forward", action: #selector(goForward), keyEquivalent: String(UnicodeScalar(NSRightArrowFunctionKey)!))
        fw.keyEquivalentModifierMask = [.command, .control]
        fw.target = self
        deskMenu.addItem(fw)
        let ro = NSMenuItem(title: "Reopen Stopped Desk", action: #selector(reopenStopped), keyEquivalent: "t")
        ro.keyEquivalentModifierMask = [.command, .shift]
        ro.target = self
        deskMenu.addItem(ro)
        let sch = NSMenuItem(title: "Schedules…", action: #selector(openSchedules), keyEquivalent: "")
        sch.target = self
        deskMenu.addItem(sch)
        let cv = NSMenuItem(title: "Conversations…", action: #selector(openConversations), keyEquivalent: "h")
        cv.keyEquivalentModifierMask = [.command, .shift]
        cv.target = self
        deskMenu.addItem(cv)
        let fk = NSMenuItem(title: "Fork Conversation in a Split", action: #selector(forkConversation), keyEquivalent: "")
        fk.target = self
        fk.toolTip = "The vendor's own fork (Claude Code, Codex) in a shell beside this desk. The original carries on."
        deskMenu.addItem(fk)
        let ho = NSMenuItem(title: "Hand Off to Another Desk…", action: #selector(handOff), keyEquivalent: "")
        ho.target = self
        ho.toolTip = "Sends the end of this desk's screen to another running desk as history. Asks first."
        deskMenu.addItem(ho)
        let chItem = NSMenuItem(title: "Changes…", action: #selector(openChanges), keyEquivalent: "g")
        chItem.keyEquivalentModifierMask = [.command, .shift]
        chItem.target = self
        deskMenu.addItem(chItem)
        let feedItem = NSMenuItem(title: "Needs You…", action: #selector(openFeed), keyEquivalent: "0")
        feedItem.keyEquivalentModifierMask = [.command, .option]
        feedItem.target = self
        deskMenu.addItem(feedItem)
        let askItem = NSMenuItem(title: "Ask Through Family Connector…", action: #selector(askThroughConnector), keyEquivalent: "")
        askItem.target = self
        askItem.toolTip = "Write a question to someone in the Family Connector. It waits in Connector's outbox until you press Send there."
        deskMenu.addItem(askItem)
        let winItem = NSMenuItem(title: "Open in New Window / Back", action: #selector(toggleDeskWindow(_:)), keyEquivalent: "o")
        winItem.keyEquivalentModifierMask = [.command, .shift]
        winItem.target = self
        winItem.toolTip = "The desk on screen in a window of its own, for another screen. From that window, back to the main one."
        deskMenu.addItem(winItem)
        let newFileItem = NSMenuItem(title: "New File…", action: #selector(newFileInDesk), keyEquivalent: "n")
        newFileItem.keyEquivalentModifierMask = [.command, .option]
        newFileItem.target = self
        newFileItem.toolTip = "A new file in the folder of the desk on screen, open in the reader to write in."
        deskMenu.addItem(newFileItem)
        let followItem = NSMenuItem(title: "Follow a Project for Claude Sourcing…", action: #selector(followForSourcing), keyEquivalent: "")
        followItem.target = self
        followItem.toolTip = "Tasks a project posts come to Needs You, to take on with your own Claude."
        deskMenu.addItem(followItem)
        let shellItem = NSMenuItem(title: "New Shell Desk", action: #selector(newShellDesk), keyEquivalent: "n")
        shellItem.target = self
        deskMenu.addItem(shellItem)
        deskMenu.addItem(.separator())
        let refresh = NSMenuItem(title: "Refresh Files", action: #selector(refreshTree), keyEquivalent: "r")
        refresh.target = self
        deskMenu.addItem(refresh)
        // Finder's key for the same thing.
        let hiddenItem = NSMenuItem(title: "Show Hidden Files", action: #selector(toggleHiddenFiles(_:)), keyEquivalent: ".")
        hiddenItem.keyEquivalentModifierMask = [.command, .shift]
        hiddenItem.target = self
        hiddenItem.state = ui.showHiddenFiles ? .on : .off
        deskMenu.addItem(hiddenItem)
        // No key equivalent: cmd-z lives in the Edit menu and reaches undoMove()
        // through the responder chain below. Two menu items sharing cmd-z would
        // leave which one fires up to AppKit.
        let live = NSMenuItem(title: "Keep Active Groups on Top", action: #selector(toggleLiveRail), keyEquivalent: "")
        live.target = self
        live.state = ui.liveRail ? .on : .off
        deskMenu.addItem(live)

        let pri = NSMenuItem(title: "Desks by Priority", action: #selector(toggleDeskPriority), keyEquivalent: "")
        pri.target = self
        pri.state = deskListMode == .priority ? .on : .off
        deskMenu.addItem(pri)
        let allD = NSMenuItem(title: "All Desks by Name", action: #selector(toggleDeskAll), keyEquivalent: "")
        allD.target = self
        allD.state = deskListMode == .all ? .on : .off
        deskMenu.addItem(allD)
        let nd = NSMenuItem(title: "Next Desk", action: #selector(nextDesk), keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!))
        nd.keyEquivalentModifierMask = [.command, .option]
        nd.target = self
        deskMenu.addItem(nd)
        let pd = NSMenuItem(title: "Previous Desk", action: #selector(prevDesk), keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!))
        pd.keyEquivalentModifierMask = [.command, .option]
        pd.target = self
        deskMenu.addItem(pd)

        let sortAZ = NSMenuItem(title: "Sort Desks A to Z", action: #selector(sortDesks), keyEquivalent: "")
        sortAZ.target = self
        deskMenu.addItem(sortAZ)
        let undo = NSMenuItem(title: "Undo Move", action: #selector(undoMove), keyEquivalent: "")
        undo.target = self
        deskMenu.addItem(undo)
        let flip = NSMenuItem(title: "Tree on Top", action: #selector(toggleTreePosition), keyEquivalent: "t")
        flip.target = self
        deskMenu.addItem(flip)
        deskMenu.addItem(.separator())

        // Splits. cmd-d reads as "divide" in every terminal that has them.
        let sr = NSMenuItem(title: "Split Right", action: #selector(splitRight), keyEquivalent: "d")
        sr.target = self
        deskMenu.addItem(sr)
        let sd = NSMenuItem(title: "Split Down", action: #selector(splitDown), keyEquivalent: "d")
        sd.keyEquivalentModifierMask = [.command, .shift]
        sd.target = self
        deskMenu.addItem(sd)
        let cp = NSMenuItem(title: "Close Pane", action: #selector(closePane), keyEquivalent: "w")
        cp.target = self
        deskMenu.addItem(cp)
        let zp = NSMenuItem(title: "Zoom Pane", action: #selector(zoomPane), keyEquivalent: "\r")
        zp.keyEquivalentModifierMask = [.command, .shift]
        zp.target = self
        deskMenu.addItem(zp)
        // Every desk, whatever group the list is on: the list only shows one
        // group, and clicking another group moves the desk on screen.
        // A new menu each time the menu bar is built: the bar is rebuilt
        // when desks.toml or keys.json changes, and a menu that is already
        // one item's submenu cannot be given to another (AppKit raises).
        let ob = NSMenuItem(title: "Open Beside", action: nil, keyEquivalent: "")
        besideMenu = NSMenu(title: "Open Beside")
        besideMenu.delegate = self
        ob.submenu = besideMenu
        deskMenu.addItem(ob)
        let sa = NSMenuItem(title: "Show All Side by Side", action: #selector(showAllBeside(_:)), keyEquivalent: "a")
        sa.keyEquivalentModifierMask = [.command, .option]
        sa.target = self
        deskMenu.addItem(sa)
        let so = NSMenuItem(title: "Show Only This Desk", action: #selector(showOnlyThis(_:)), keyEquivalent: "1")
        so.keyEquivalentModifierMask = [.command, .option]
        so.target = self
        deskMenu.addItem(so)
        let cb = NSMenuItem(title: "Take Desk Off Screen", action: #selector(closeBeside), keyEquivalent: "w")
        cb.keyEquivalentModifierMask = [.command, .option]
        cb.target = self
        deskMenu.addItem(cb)
        let nx = NSMenuItem(title: "Next Pane", action: #selector(nextPane), keyEquivalent: "]")
        nx.target = self
        deskMenu.addItem(nx)
        let pv = NSMenuItem(title: "Previous Pane", action: #selector(prevPane), keyEquivalent: "[")
        pv.target = self
        deskMenu.addItem(pv)

        deskMenu.addItem(.separator())
        let agentsItem = NSMenuItem(title: "Agents…", action: #selector(openAgents), keyEquivalent: "a")
        agentsItem.keyEquivalentModifierMask = [.command, .shift]
        agentsItem.target = self
        deskMenu.addItem(agentsItem)
        let usage = NSMenuItem(title: "Usage…", action: #selector(openMeter), keyEquivalent: "u")
        usage.keyEquivalentModifierMask = [.command, .shift]
        usage.target = self
        deskMenu.addItem(usage)
        let mail = NSMenuItem(title: "Agent Mail…", action: #selector(openMailbox), keyEquivalent: "m")
        mail.keyEquivalentModifierMask = [.command, .shift]
        mail.target = self
        deskMenu.addItem(mail)
        deskItem.submenu = deskMenu
        applyKeyMap(to: main)
        NSApp.mainMenu = main
    }

    /// Your shortcuts from keys.json over the built-in ones (see KeyMap).
    /// Problems in the file are kept for Settings to show.
    var keyMapProblems: [String] = []
    var keyMapStamp: Date?
    func applyKeyMap(to main: NSMenu) {
        keyMapStamp = (try? FileManager.default.attributesOfItem(atPath: KeyMap.path))?[.modificationDate] as? Date
        guard let map = KeyMap.load() else { keyMapProblems = []; return }
        keyMapProblems = map.problems
        guard !map.shortcuts.isEmpty else { return }
        var leaves: [NSMenuItem] = []
        func walk(_ m: NSMenu) {
            for it in m.items { if let s = it.submenu { walk(s) } else if !it.isSeparatorItem { leaves.append(it) } }
        }
        walk(main)
        func current(_ it: NSMenuItem) -> KeyMap.Shortcut? {
            guard !it.keyEquivalent.isEmpty else { return nil }
            var mods = it.keyEquivalentModifierMask.rawValue
            let k = it.keyEquivalent
            if k.count == 1, k.uppercased() == k, k.lowercased() != k { mods |= Commands.Mods.shift }
            return KeyMap.Shortcut(key: k.lowercased(), modifiers: mods & (Commands.Mods.command | Commands.Mods.shift | Commands.Mods.option | Commands.Mods.control))
        }
        let given = Set(map.shortcuts.values.filter { $0 != .none })
        for it in leaves {
            if let sc = map.shortcuts[KeyMap.normal(it.title)] {
                it.keyEquivalent = sc.key
                it.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: sc.modifiers)
            } else if let c = current(it), given.contains(c) {
                // Its key now belongs to the command you gave it to.
                it.keyEquivalent = ""
            }
        }
        let known = Set(leaves.map { KeyMap.normal($0.title) })
        for name in map.shortcuts.keys where !known.contains(name) {
            keyMapProblems.append("No command called \u{201C}\(name)\u{201D}. ⌘⇧P lists them all.")
        }
    }

    /// Back in front: if keys.json changed meanwhile, apply it.
    func applicationDidBecomeActive(_ n: Notification) {
        // Back in front of it: the desk on screen is seen again.
        for s in onScreen { s.isVisible = true }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: KeyMap.path))?[.modificationDate] as? Date
        if stamp != keyMapStamp { installMenu() }
    }

    /// Coldfall behind another app: the desk on screen isn't being looked
    /// at, so an answer that lands now is still news when you come back.
    func applicationDidResignActive(_ n: Notification) {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        for s in onScreen { s.isVisible = false }
    }

    @objc func jump(_ sender: NSMenuItem) { open(sender.tag) }

    /// cmd-0: the desk that has waited longest for you.
    @objc func jumpToWaiting() {
        guard let name = NeedsYou.next(in: sidebar.waiting, current: visible?.desk.name) else { NSSound.beep(); return }
        showDesk(named: name)
    }
    /// "Not this one yet": the desk on screen goes to the back of the
    /// waiting queue, still marked, and you go to the next one.
    @objc func deferDesk() {
        guard let s = visible else { NSSound.beep(); return }
        let name = s.desk.name
        sidebar.deferred[name] = Date()
        // Keep it in the queue: looking at it would otherwise have read it.
        if !s.isBlocked { s.markUnread() }
        let rest = sidebar.waiting.filter { $0 != name }
        guard let next = rest.first(where: { sidebar.deferred[$0] == nil }) ?? rest.first else { NSSound.beep(); return }
        showDesk(named: next)
    }

    // MARK: - schedules

    let schedules = SchedulesPanel()
    /// The due time each schedule was last dealt with, from the run log.
    lazy var scheduleHandled: [String: Date] = {
        var m: [String: Date] = [:]
        for r in Schedule.runs() { m[r.name] = max(m[r.name] ?? .distantPast, Date(timeIntervalSince1970: r.at)) }
        return m
    }()
    let schedulesSince = Date()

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

    // MARK: - conversations

    let transcripts = TranscriptsPanel()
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

    // MARK: - back, forward, reopen

    var history = VisitHistory()
    var closedDesks = ClosedDesks()
    /// Going back or forward mustn't itself count as a new visit.
    var steppingHistory = false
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

    /// A desk saving its notes before it stops (WrapUp).
    struct Wrapping {
        let session: DeskSession, code: String, sent: Date
        var reply: WrapUp.Reply?
        var replyAt = Date()
        var carriedOn = false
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
    var wraps: [String: Wrapping] = [:]

    /// Desks that asked to close themselves, until their reply is finished.
    var closeAsked: [String: (session: DeskSession, at: Date)] = [:]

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

    /// The last week's report, for budgets on desks and the Start screen.
    var lastReport: Usage.Report?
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

    /// The desk shown at launch, or stopped, and not yet started. By name,
    /// not index: the list moves under it.
    var waitingName: String?
    /// Desks that were running when Coldfall last closed and aren't back.
    var restoreOffer: [String] = []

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
    var stoppedNote: NSView?

    // MARK: - keep active groups on top

    /// When each desk was last opened, for "most recently used".
    var lastVisited: [String: Date] = [:]
    var liveTimer: Timer?
    var lastLiveApply = Date.distantPast

    /// The Desks section by priority, or by group.
    @objc func toggleDeskPriority() { setDeskList(deskListMode == .priority ? .group : .priority) }
    /// The Desks section as every desk by name, or by group.
    @objc func toggleDeskAll() { setDeskList(deskListMode == .all ? .group : .all) }

    var deskListMode: DeskListMode { DeskListMode(byPriority: ui.desksByPriority, all: ui.desksAll) }
    func setDeskList(_ m: DeskListMode) {
        ui.desksByPriority = m == .priority
        ui.desksAll = m == .all
        ui.save()
        sidebar.mode = m
        fitRail()
        installMenu()
    }

    /// The desk after, or before, this one in the list as it is shown. By
    /// priority, that walks who needs you first.
    @objc func nextDesk() { stepDesk(1) }
    @objc func prevDesk() { stepDesk(-1) }
    func stepDesk(_ d: Int) {
        let here = waitingName ?? visible?.desk.name
        guard let n = DeskOrder.step(sidebar.shownOrder, from: here, by: d) else { NSSound.beep(); return }
        showDesk(named: n)
    }

    @objc func toggleLiveRail() {
        ui.liveRail.toggle()
        ui.save()
        sidebar.liveOn = ui.liveRail
        applyLiveOrder(force: true)
        installMenu()
    }

    /// A group was picked in the Groups section: its desk used most recently,
    /// else one that's running, else its first.
    func goToGroup(_ g: String?) {
        let members = desks.indices.filter { desks[$0].group == g && !desks[$0].hidden }
        guard !members.isEmpty else { return }
        let recent = members.max { (lastVisited[desks[$0].name] ?? .distantPast) < (lastVisited[desks[$1].name] ?? .distantPast) }
        let pick = (recent.flatMap { lastVisited[desks[$0].name] != nil ? $0 : nil })
            ?? members.first { sessions[desks[$0].name]?.started == true } ?? members[0]
        if sessions[desks[pick].name]?.started == true { show(pick) } else { showWaiting(pick) }
    }

    /// The desks get up to 70% of the left column, as much as they need;
    /// the file tree has the rest. Desks are what you came for.
    func fitRail() {
        guard !ui.simple else { return }
        let h = rail.bounds.height
        let want = ui.treeOnTop ? h * 0.5 : min(sidebar.contentHeight + 8, h * 0.7)
        rail.setPosition(max(120, min(want, h - 120)), ofDividerAt: 0)
    }


    // MARK: - opening desks from outside (coldfall-cli open)

    var lastRemoteServe = Date.distantPast
    var lastRemoteStatus = Date.distantPast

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
                if r.action == "read" || r.action == "send" { serveReadSend(r); continue }
                if r.action == "sleep" { serveSleep(r); continue }
                if r.action == "close" { serveClose(r); changed = true; continue }
                // From a newer coldfall-cli: never taken for "open".
                guard RemoteOpen.opens(r) else {
                    if RemoteOpen.claim(r) { RemoteOpen.answer(r, RemoteOpen.Answer(.empty, "This Coldfall doesn't know how to \(r.action ?? ""). Update it first.")) }
                    continue
                }
                if r.action == "notify" || r.action == "unnotify" { serveNotify(r); continue }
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
                                            signaled: s?.isSignaled, wrapping: wraps[d.name] != nil || closeAsked[d.name] != nil)
            }))
        }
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

    /// Pin a desk to the top of the rail, or take it back off. Saved in
    /// desks.toml as `pinned = true`.
    /// Give a desk its own colour, or take it away. Saved to desks.toml.
    func colorDesk(_ i: Int, _ color: String?) {
        guard desks.indices.contains(i), desks[i].color != color else { return }
        desks[i].color = color
        persist()
        sessions[desks[i].name]?.desk = desks[i]
        refreshRail()
        refreshTabs(sidebar.status)
    }

    func pinDesk(_ i: Int, _ on: Bool) {
        guard desks.indices.contains(i), desks[i].pinned != on else { return }
        desks[i].pinned = on
        persist()
        refreshRail()
    }

    func watchLiveRail() {
        applyLiveOrder(force: true)
        liveTimer = Timer.inEveryMode(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.applyLiveOrder() }
    }

    /// Reorder groups by activity, at a calm moment: not while the pointer
    /// is over the rail, not mid-drag, and not more than every 30 seconds.
    /// Only the display moves; desks.toml, and so cmd-1..9, keep your order.
    func applyLiveOrder(force: Bool = false) {
        guard ui.liveRail else {
            if sidebar.groupOrder != nil { sidebar.groupOrder = nil; refreshRail() }
            return
        }
        if !force {
            guard !sidebar.pointerInside, !sidebar.isDragging,
                  Date().timeIntervalSince(lastLiveApply) >= 30 else { return }
        }
        var waiting: [String: Date] = [:], used: [String: Date] = [:]
        for (name, s) in sessions {
            if s.activity == .ready || s.activity == .blocked, let l = s.lastOutput { waiting[name] = l }
            if let l = s.lastOutput { used[name] = l }
        }
        for (name, d) in lastVisited { used[name] = max(used[name] ?? .distantPast, d) }
        let order = DeskOrder.liveGroups(desks, waiting: waiting, used: used)
        lastLiveApply = Date()
        guard order != sidebar.groupOrder else { return }
        sidebar.groupOrder = order
        refreshRail()
    }

    // MARK: - agents installed after the first run

    var offerTimer: Timer?

    /// Look for installed agents with no desk now, whenever the app comes
    /// back to the front (you may have just installed one in Terminal), and
    /// once a minute.
    func watchNewAgents() {
        DeskConfig.warmLoginShellPath { [weak self] in self?.checkOffers(); self?.checkAgentVersions() }
        checkOffers()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.checkOffers() }
        offerTimer = Timer.inEveryMode(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.checkOffers() }
    }

    /// Ask each installed agent its version, once per launch, and say which
    /// ones changed since last time. Local only: no model call, no tokens.
    func checkAgentVersions() {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        showAgentNews()
        DispatchQueue.global(qos: .utility).async {
            let now = AgentVersions.current()
            DispatchQueue.main.async { [weak self] in self?.noteVersions(now) }
        }
    }

    /// Versions just read: say which changed since the last reading.
    func noteVersions(_ now: [String: String]) {
        guard !now.isEmpty else { return }
        for c in AgentVersions.changes(from: ui.agentVersions, to: now) {
            // Keep where it started, if an earlier update is still unread.
            let from = ui.agentUpdates[c.runtime]?.first ?? c.from
            ui.agentUpdates[c.runtime] = [from, c.to]
        }
        ui.agentVersions.merge(now) { $1 }
        ui.save()
        showAgentNews()
    }

    /// A desk's agent has just been launched: note which version of it is
    /// installed, so a question that can't be read later can say whether
    /// Coldfall has ever read one from that version. An agent updates itself
    /// while Coldfall stays open, so this is also when an update is noticed.
    func stampAgent(_ s: DeskSession) {
        guard !CommandLine.arguments.contains("--snapshot") else { return }
        let d = s.desk
        let key = s.launchName ?? d.name
        ui.deskAgents[key] = nil
        guard let bin = PromptCheck.bin(for: d) else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let path = DeskConfig.which(bin), let v = AgentVersions.version(of: path) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.ui.deskAgents[key] = PromptCheck.Stamp(runtime: d.runtime, version: v).pair
                self.ui.deskAgents = PromptCheck.pruned(self.ui.deskAgents, keeping:
                    Set(self.desks.map(\.name)).union(self.sessions.values.compactMap(\.launchName)))
                self.noteVersions([d.runtime: v])
            }
        }
    }

    /// The agent a desk was started on, when that is known.
    func stamp(of s: DeskSession) -> PromptCheck.Stamp? {
        PromptCheck.Stamp(ui.deskAgents[s.launchName ?? s.desk.name])
    }

    /// The choices a waiting desk is showing. Reading them is also the
    /// record that this agent's version can be read.
    func choices(of s: DeskSession, on screen: String) -> Prompt? {
        guard let p = Prompt.parse(screen: screen) else { return nil }
        if let r = PromptCheck.noting(ui.choicesRead, stamp(of: s)) {
            ui.choicesRead = r
            ui.save()
        }
        return p
    }

    func showAgentNews() {
        sidebar.choicesRead = ui.choicesRead
        sidebar.agentNews = ui.agentUpdates.keys.sorted().compactMap { rt in
            guard let v = ui.agentUpdates[rt], v.count == 2 else { return nil }
            return AgentVersions.Change(runtime: rt, from: v[0], to: v[1])
        }
    }

    func checkOffers() {
        let dismissed = Set(ui.dismissedOffers)
        let snapshot = desks
        DispatchQueue.global(qos: .utility).async {
            let missing = AgentOffer.missing(installed: AgentOffer.installed(), desks: snapshot, dismissed: dismissed)
            DispatchQueue.main.async { [weak self] in self?.sidebar.offers = missing }
        }
    }

    func addOfferedDesk(_ runtime: String) {
        let d = AgentOffer.desk(for: runtime, in: desks)
        desks.append(d)
        guard persist() else { return }
        desks = DeskOrder.grouped(desks)
        sidebar.offers.removeAll { $0 == runtime }
        refreshRail()
    }

    /// A runtime whose last desk was removed isn't offered again.
    func noteRemovedRuntimes(before: [Desk], after: [Desk]) {
        for rt in AgentOffer.removed(before: before, after: after) { dismissOffer(rt) }
    }

    /// The needs-you line's Clear: every waiting desk counts as seen.
    func clearWaiting() {
        for name in sidebar.waiting { sessions[name]?.markSeen() }
    }

    func dismissOffer(_ runtime: String) {
        if !ui.dismissedOffers.contains(runtime) { ui.dismissedOffers.append(runtime); ui.save() }
        sidebar.offers.removeAll { $0 == runtime }
    }

    /// Out of the rail and cmd-1..9, kept in desks.toml. A running desk is
    /// offered a stop too, so a desk you can't see isn't quietly holding a
    /// gigabyte; its conversation comes back when it is opened again.
    func hideDesk(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        var stop = false
        if let s = sessions[d.name], s.started {
            let a = NSAlert()
            a.messageText = "Hide the \(d.name) desk?"
            var info = "It's running"
            if let m = memory[d.name] { info += " and using about \(m)" }
            info += ". Stop it too, so it isn't using memory while hidden?"
            if let after = Resume.afterRestart(d) { info += "\n\n" + after }
            info += "\n\nShow hidden desks from the bottom of the rail, or open one with cmd-P."
            a.informativeText = info
            a.addButton(withTitle: "Hide and Stop")
            a.addButton(withTitle: "Hide, Keep Running")
            a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: stop = true
            case .alertSecondButtonReturn: stop = false
            default: return
            }
        }
        guard let i = deskIndex(d.name) else { return }
        desks[i].hidden = true
        persist()
        if stop { endDesk(d) }
        refreshRail()
        // Hidden while on screen: show something that is still in the rail.
        if visible?.desk.name == d.name || waitingName == d.name,
           let j = desks.firstIndex(where: { !$0.hidden && $0.name != d.name }) { open(j) }
    }

    func unhideDesk(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        desks[i].hidden = false
        persist()
        refreshRail()
    }

    /// Rebuild the rail and the Desks menu, keeping the selection.
    func refreshRail() {
        sidebar.build(desks: desks)
        installMenu()
        if let v = visible, let j = desks.firstIndex(where: { $0.name == v.desk.name }) { sidebar.select(j) }
    }

    var inventoryWindow: InventoryWindow?
    /// Desks whose servers, hooks, skills or plugins changed since they were
    /// last looked at: name -> how many. Shown on the desk's row.
    var inventoryNews: [String: Int] = [:]

    /// On a desk's start: compare what it has with what was last seen. The
    /// first time there is nothing to compare, so that becomes the baseline.
    func checkInventory(_ d: Desk) {
        guard d.runtime != "shell" else { return }
        let inv = Inventory.of(d)
        guard let before = InventorySeen.baseline(desk: d.name, runtime: d.runtime, current: inv.seen) else {
            InventorySeen.markSeen(desk: d.name, runtime: d.runtime, seen: inv.seen); return
        }
        let n = inv.changes(since: before).count
        inventoryNews[d.name] = n > 0 ? n : nil
    }

    func showInventory(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        let inv = Inventory.of(d)
        let before = InventorySeen.baseline(desk: d.name, runtime: d.runtime, current: inv.seen)
        inventoryWindow = InventoryWindow(desk: d, inventory: inv, changes: before.map { inv.changes(since: $0) })
        // Looked at: this is now what the desk has. Account-wide items count
        // as seen for every desk of this runtime, so the same plugin does not
        // have to be dismissed desk by desk.
        InventorySeen.markSeen(desk: d.name, runtime: d.runtime, seen: inv.seen)
        inventoryNews[d.name] = nil
        clearSharedNews(runtime: d.runtime, except: d.name)
        inventoryWindow?.showWindow(nil)
        inventoryWindow?.window?.makeKeyAndOrderFront(nil)
    }

    /// The other desks of this runtime may have been showing the same
    /// account-wide change. Recount them now it has been seen.
    func clearSharedNews(runtime: String, except name: String) {
        let others = desks.filter { $0.runtime == runtime && $0.name != name && inventoryNews[$0.name] != nil }
        guard !others.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let counts = others.map { d -> (String, Int) in
                let inv = Inventory.of(d)
                let before = InventorySeen.baseline(desk: d.name, runtime: d.runtime, current: inv.seen)
                return (d.name, before.map { inv.changes(since: $0).count } ?? 0)
            }
            DispatchQueue.main.async {
                for (n, c) in counts { self.inventoryNews[n] = c > 0 ? c : nil }
            }
        }
    }

    /// Which of the folder's MCP servers this desk starts. Saved at once;
    /// takes effect the next time the desk starts.
    func editMcp(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        let servers = McpTrim.servers(for: d)
        let claude = d.runtime == "claude"
        let a = NSAlert()
        a.messageText = "MCP servers for \(d.name)"
        guard !servers.isEmpty else {
            a.informativeText = claude
                ? "This desk's folder has no .mcp.json, so there are no local MCP servers to switch off. "
                  + "claude.ai connectors and plugins are managed in Claude itself."
                : "Codex has no MCP servers set up in ~/.codex/config.toml, so there's nothing to switch off."
            a.runModal(); return
        }
        let (alert, boxes) = mcpAlert(for: d, servers: servers)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Keep entries for servers not in .mcp.json right now, so a server
        // that comes back later is still off for this desk.
        let listed = Set(servers)
        guard let i = deskIndex(d.name) else { return }
        desks[i].mcpOff = d.mcpOff.filter { !listed.contains($0) }
            + zip(servers, boxes).filter { $0.1.state == .off }.map(\.0)
        persist()
    }

    /// The chooser itself, with a checkbox per server. Separate so a
    /// snapshot can draw it without running it.
    func mcpAlert(for d: Desk, servers: [String]) -> (NSAlert, [NSButton]) {
        let claude = d.runtime == "claude"
        let a = NSAlert()
        a.messageText = "MCP servers for \(d.name)"
        var info = "Each one is a separate program this desk starts, with its own memory. "
            + "Untick the ones this desk doesn't need. "
            + (claude ? "claude.ai connectors and plugins aren't affected. " : "")
            + "Takes effect the next time the desk starts."
        if let c = d.command, !c.isEmpty, !claude {
            info += "\n\nThis desk runs its own command, so Coldfall can't pass the choice to Codex."
        } else if let c = d.command, !c.isEmpty, !McpTrim.commandHonors(c) {
            info += "\n\nThis desk runs its own command, which doesn't pass the choice on to Claude yet. "
                + "Add --settings \"$\(McpTrim.envKey)\" to the claude line in that script when the variable is set."
        }
        a.informativeText = info
        let boxes = servers.map { s -> NSButton in
            let b = NSButton(checkboxWithTitle: s, target: nil, action: nil)
            b.state = d.mcpOff.contains(s) ? .off : .on
            return b
        }
        let stack = NSStackView(views: boxes)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 280, height: CGFloat(boxes.count) * 24)
        a.accessoryView = stack
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        return (a, boxes)
    }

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

    /// Drag in the rail. Saved at once, and the menu is rebuilt so cmd-1..9
    /// follow the order on screen.
    func moveDesk(_ i: Int, to drop: DeskDrop) {
        reorder(DeskOrder.grouped(DeskOrder.move(desks, from: i, to: drop)))
    }

    /// Drag a group's header: the whole group moves.
    func moveGroup(_ g: String, before: String?) {
        reorder(DeskOrder.moveGroup(desks, g, before: before))
    }

    /// Groups and desks A to Z, once. Dragging afterwards still works, so this
    /// asks first: the order it replaces is not kept anywhere.
    @objc func sortDesks() {
        let sorted = DeskOrder.sortedAZ(desks)
        guard sorted.map(\.name) != desks.map(\.name) else { return }
        let a = NSAlert()
        a.messageText = "Sort desks A to Z?"
        a.informativeText = "Groups and the desks in each group are sorted by name. Ungrouped desks stay on top. You can still drag desks and groups afterwards."
        a.addButton(withTitle: "Sort"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        reorder(sorted)
    }

    /// Save a new order, and rebuild the menu so cmd-1..9 follow the rail.
    private func reorder(_ next: [Desk]) {
        let key = { (ds: [Desk]) in ds.map { "\($0.name)|\($0.group ?? "")" } }
        guard key(next) != key(desks) else { return }
        desks = next
        persist()
        sidebar.build(desks: desks)
        installMenu()
        if let v = visible, let j = desks.firstIndex(where: { $0.name == v.desk.name }) { sidebar.select(j) }
    }

    /// The safe half of deleting an agent: show it, let them decide.
    func revealAgent(_ i: Int) {
        guard desks.indices.contains(i), let agent = desks[i].agent else { return }
        let root = desks[i].resolvedCwd
        let candidates = [
            "\(root)/.claude/agents/\(agent).md",
            "\(root)/.github/agents/\(agent).agent.md",
            NSString(string: "~/.claude/agents/\(agent).md").expandingTildeInPath,
        ]
        if let hit = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: hit)])
        } else {
            let a = NSAlert()
            a.messageText = "No definition found for \(agent)"
            a.informativeText = "Looked in .claude/agents, .github/agents and ~/.claude/agents."
            a.runModal()
        }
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

    /// One default per runtime. Marking a desk clears the flag on its siblings
    /// but leaves other runtimes alone, so a Claude home and a Codex home can
    /// both exist.
    func makeDefault(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let rt = desks[i].runtime
        for j in desks.indices where desks[j].runtime == rt { desks[j].isDefault = false }
        desks[i].isDefault = true
        persist()
        sidebar.build(desks: desks)
        if let v = visible, let j = desks.firstIndex(where: { $0.name == v.desk.name }) {
            sidebar.select(j)
        }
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
            for p in forPhones { self.phonePush.send(p.kind, desk: p.desk, waiting: max(waiting + notices.count, 1)) }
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
    var onScreen: [DeskSession] { slots.compactMap(\.session) }
    func slotIndex(of s: DeskSession) -> Int? { slots.firstIndex { $0.session === s } }
    /// The desk pane commands act on: the one with the keys.
    var activeSession: DeskSession? { visible }

    var besideMenu = NSMenu(title: "Open Beside")
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === besideMenu else { return }
        menu.removeAllItems()
        let all = desks.map { (name: $0.name, group: $0.group, running: sessions[$0.name]?.started == true, hidden: $0.hidden) }
        let list = DeskGrid.choices(all, onScreen: onScreen.map(\.desk.name))
        if list.isEmpty {
            menu.addItem(NSMenuItem(title: visible == nil ? "No desk on screen" : (slots.count >= DeskGrid.most ? "The screen is full" : "No other desks"), action: nil, keyEquivalent: ""))
            return
        }
        var wasRunning = list.first?.running ?? false
        for c in list {
            if wasRunning && !c.running { menu.addItem(.separator()) }
            wasRunning = c.running
            let it = NSMenuItem(title: c.title, action: #selector(openBesideFromMenu(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = c.name
            menu.addItem(it)
        }
    }
    @objc func openBesideFromMenu(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let i = deskIndex(name) else { return }
        openBeside(i)
    }

    /// Put a desk next to the ones on screen, starting it if need be. It
    /// goes after the desk that has the keys, and takes them.
    func openBeside(_ i: Int) {
        guard desks.indices.contains(i) else { return }
        let d = desks[i]
        if let w = deskWindows[d.name] { w.front(); return }
        if let k = slots.firstIndex(where: { $0.session?.desk.name == d.name }) { focusSlot(k); return }
        guard visible != nil, DeskGrid.canAdd(d.name, onScreen: onScreen.map(\.desk.name)) else { NSSound.beep(); return }
        // A new place with the keys and nothing in it yet: show() fills it,
        // and finds no desk there to take off the screen.
        _ = addSlot(after: keySlot)
        keySlot += 1
        visible = nil
        show(i)
    }

    /// A tab's right-click menu: its desk's own, as in the list. For a desk
    /// that is on screen, putting it beside or peeking at it means nothing,
    /// and taking it off the screen does.
    func tabMenu(_ name: String) -> NSMenu? {
        guard let i = deskIndex(name), let m = sidebar.actionMenu(for: i) else { return nil }
        guard slots.contains(where: { $0.session?.desk.name == name }) else { return m }
        for it in m.items where it.title == "Open Beside" || it.title == "Peek" { m.removeItem(it) }
        if slots.count > 1 {
            let off = NSMenuItem(title: "Take Off Screen", action: #selector(takeOffFromMenu(_:)), keyEquivalent: "")
            off.target = self
            off.representedObject = name
            m.insertItem(off, at: 0)
            if m.items.count > 1, !m.items[1].isSeparatorItem { m.insertItem(.separator(), at: 1) }
        }
        while m.items.first?.isSeparatorItem == true { m.removeItem(at: 0) }
        addScreenItems(to: m, for: name)
        addTabGroupItems(to: m, for: name)
        return m
    }
    // MARK: tab order and tab groups (TabLayout in the core)

    /// The row's tabs as last drawn, folded ones left out.
    var tabRow: [String] = []

    /// Change the arrangement, keep it, and redraw the row.
    func changeTabs(_ change: (inout TabLayout) -> Void) {
        change(&ui.tabLayout)
        ui.tabLayout.prune(keeping: Set(desks.map(\.name)))
        ui.save()
        refreshTabs(sidebar.status)
    }

    /// The tab-group lines at the end of a tab's right-click menu.
    func addTabGroupItems(to m: NSMenu, for name: String) {
        let own = ui.tabLayout.group(of: name)
        m.addItem(.separator())
        let new = NSMenuItem(title: "Add to New Tab Group…", action: #selector(newTabGroup(_:)), keyEquivalent: "")
        new.target = self
        new.representedObject = name
        m.addItem(new)
        for (i, g) in ui.tabLayout.groups.enumerated() where i != own {
            let item = NSMenuItem(title: "Add to “\(g.name)”", action: #selector(addToTabGroup(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [name, String(i)]
            item.image = Controller.swatch(g.color)
            m.addItem(item)
        }
        if own != nil {
            let out = NSMenuItem(title: "Remove from Tab Group", action: #selector(leaveTabGroup(_:)), keyEquivalent: "")
            out.target = self
            out.representedObject = name
            m.addItem(out)
        }
    }

    /// A small round swatch of a palette colour, for a menu line.
    static func swatch(_ color: String) -> NSImage? {
        guard let c = DeskTint.color(color) else { return nil }
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            c.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    /// Ask for a tab group's name. Nil when cancelled.
    func askTabGroupName(title: String, was: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = "Shown on a coloured label in front of its tabs. Click the label to fold them away."
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.stringValue = was
        f.placeholderString = "Group name"
        a.accessoryView = f
        // Laid out first, or the alert gives the keys to its first button.
        a.layout()
        a.window.initialFirstResponder = f
        return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
    }

    @objc func newTabGroup(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let title = askTabGroupName(title: "New tab group", was: "") else { return }
        changeTabs { $0.newGroup(named: title, with: name) }
    }
    @objc func addToTabGroup(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? [String], v.count == 2, let g = Int(v[1]) else { return }
        changeTabs { $0.add(v[0], to: g, shown: self.tabRow) }
    }
    @objc func leaveTabGroup(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        changeTabs { $0.ungroup(name) }
    }

    /// A group label's right-click menu: rename, recolour, ungroup.
    func tabGroupMenu(_ g: Int) -> NSMenu? {
        guard ui.tabLayout.groups.indices.contains(g) else { return nil }
        let group = ui.tabLayout.groups[g]
        let m = NSMenu()
        let rename = NSMenuItem(title: "Rename…", action: #selector(renameTabGroup(_:)), keyEquivalent: "")
        rename.target = self; rename.tag = g
        m.addItem(rename)
        let fold = NSMenuItem(title: group.collapsed ? "Show Its Tabs" : "Fold Its Tabs Away", action: #selector(foldTabGroup(_:)), keyEquivalent: "")
        fold.target = self; fold.tag = g
        m.addItem(fold)
        m.addItem(.separator())
        for c in DeskColor.palette {
            let item = NSMenuItem(title: c.name.capitalized, action: #selector(colorTabGroup(_:)), keyEquivalent: "")
            item.target = self; item.tag = g
            item.representedObject = c.name
            item.image = Controller.swatch(c.name)
            item.state = c.name == group.color ? .on : .off
            m.addItem(item)
        }
        m.addItem(.separator())
        let un = NSMenuItem(title: "Ungroup", action: #selector(dissolveTabGroup(_:)), keyEquivalent: "")
        un.target = self; un.tag = g
        m.addItem(un)
        return m
    }
    @objc func renameTabGroup(_ sender: NSMenuItem) {
        guard ui.tabLayout.groups.indices.contains(sender.tag),
              let title = askTabGroupName(title: "Rename tab group", was: ui.tabLayout.groups[sender.tag].name) else { return }
        changeTabs { $0.rename(sender.tag, to: title) }
    }
    @objc func foldTabGroup(_ sender: NSMenuItem) { changeTabs { $0.toggle(sender.tag) } }
    @objc func colorTabGroup(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? String else { return }
        changeTabs { $0.recolor(sender.tag, to: c) }
    }
    @objc func dissolveTabGroup(_ sender: NSMenuItem) { changeTabs { $0.dissolve(sender.tag) } }

    @objc func takeOffFromMenu(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let k = slots.firstIndex(where: { $0.session?.desk.name == name }) else { return }
        closeSlot(k)
    }

    /// A new, empty place in the grid.
    @discardableResult
    func addSlot(after k: Int? = nil) -> DeskSlot {
        let slot = DeskSlot()
        Theme.paint(slot.view, Theme.ui.sidebar)
        slots.insert(slot, at: min((k ?? slots.count - 1) + 1, slots.count))
        deskSplit.set(slots.map(\.view))
        return slot
    }

    /// Draw `s` in a place, pinned to it.
    func mount(_ s: DeskSession, in slot: DeskSlot) {
        if let old = slot.session, old !== s { old.container.removeFromSuperview() }
        slot.session = s
        s.container.delegate = self
        s.container.translatesAutoresizingMaskIntoConstraints = false
        guard s.container.superview !== slot.view else { return }
        slot.view.addSubview(s.container)
        NSLayoutConstraint.activate([
            s.container.topAnchor.constraint(equalTo: slot.view.topAnchor),
            s.container.bottomAnchor.constraint(equalTo: slot.view.bottomAnchor),
            s.container.leadingAnchor.constraint(equalTo: slot.view.leadingAnchor),
            s.container.trailingAnchor.constraint(equalTo: slot.view.trailingAnchor),
        ])
    }

    /// Move the keys to the desk in place `k`. The list, the tabs, the
    /// explorer and the meter follow it, as they follow a desk you choose.
    func focusSlot(_ k: Int, takeKeys: Bool = true) {
        guard slots.indices.contains(k), let s = slots[k].session else { return }
        keySlot = k
        visible = s
        let d = s.desk
        lastVisited[d.name] = Date()
        if !steppingHistory { history.visit(d.name) }
        notifier.clear(desk: d.name)
        if ui.lastDesk != d.name { ui.lastDesk = d.name; ui.save() }
        syncPairFocus()
        meter.currentDesk = d.name
        watcher.start(root: d.resolvedCwd)
        tree.setRoot(d.resolvedCwd)
        if let i = deskIndex(d.name) { sidebar.select(i) }
        window.title = "Project Coldfall — \(d.name)"
        strip.setContext(d.name)
        updateTermHeader()
        if takeKeys { window.makeFirstResponder(s.focusedPane.terminal.view) }
    }

    /// Take the desk in place `k` off the screen. It keeps running. The
    /// last one stays: a window shows at least one desk.
    func closeSlot(_ k: Int) {
        guard slots.count > 1, slots.indices.contains(k) else { return }
        let hadKeys = k == keySlot
        if let s = slots[k].session {
            s.container.removeFromSuperview()
            s.isVisible = false
            s.setPair(false, key: true)
        }
        let next = DeskGrid.keyAfterRemoving(k, key: keySlot, count: slots.count)
        slots.remove(at: k)
        keySlot = next
        deskSplit.set(slots.map(\.view))
        if hadKeys || visible == nil { focusSlot(next) } else { syncPairFocus(); refreshTabs(sidebar.status) }
    }

    /// The desk a tab's menu item is about, or the one with the keys.
    func deskFor(_ sender: Any?) -> String? {
        (sender as? NSMenuItem)?.representedObject as? String ?? visible?.desk.name
    }

    /// Show All Side by Side: the tab row's desks on screen at once, in its
    /// order, six at most (see DeskGrid.allBeside), with the keys on the desk
    /// it was asked from. Desks it leaves off keep running as tabs.
    @objc func showAllBeside(_ sender: Any?) {
        guard let keep = deskFor(sender) else { return }
        let want = DeskGrid.allBeside(row: tabRow, keep: keep).shown.filter { deskIndex($0) != nil }
        guard want.count > 1, let first = want.first else { NSSound.beep(); return }
        showOnly(first)
        for n in want.dropFirst() { if let i = deskIndex(n) { openBeside(i) } }
        if let k = slots.firstIndex(where: { $0.session?.desk.name == keep }) { focusSlot(k) }
        refreshTabs(sidebar.status)
    }

    /// Show Only This Desk: back to one screen. The others leave it and keep running.
    @objc func showOnlyThis(_ sender: Any?) {
        guard let keep = deskFor(sender) else { return }
        showOnly(keep)
        refreshTabs(sidebar.status)
    }

    func showOnly(_ name: String) {
        guard let i = deskIndex(name) else { return }
        if let k = slots.firstIndex(where: { $0.session?.desk.name == name }) { focusSlot(k) } else { show(i) }
        for k in slots.indices.reversed() where slots.count > 1 && slots[k].session?.desk.name != name { closeSlot(k) }
        if let k = slots.firstIndex(where: { $0.session?.desk.name == name }) { focusSlot(k) }
    }

    /// The two items at the top of a tab's menu.
    func addScreenItems(to m: NSMenu, for name: String) {
        let pick = DeskGrid.allBeside(row: tabRow, keep: name)
        var at = 0
        if pick.shown.count > 1 {
            let all = NSMenuItem(title: pick.left > 0 ? "Show All Side by Side (\(pick.shown.count) of \(pick.shown.count + pick.left) tabs)" : "Show All Side by Side",
                                 action: #selector(showAllBeside(_:)), keyEquivalent: "")
            all.target = self; all.representedObject = name
            all.toolTip = "Every tab in the row on screen at once, left to right, six at most. Nothing stops."
            m.insertItem(all, at: at); at += 1
        }
        if slots.count > 1 {
            let only = NSMenuItem(title: "Show Only This Desk", action: #selector(showOnlyThis(_:)), keyEquivalent: "")
            only.target = self; only.representedObject = name
            only.toolTip = "Back to one screen: this desk. The others keep running as tabs."
            m.insertItem(only, at: at); at += 1
        }
        if at > 0, m.items.count > at, !m.items[at].isSeparatorItem { m.insertItem(.separator(), at: at) }
    }

    /// Take the desk that has the keys off the screen. It keeps running.
    @objc func closeBeside() {
        guard slots.count > 1 else { return }
        closeSlot(keySlot)
    }

    /// A pane header dragged over the grid: the place under the pointer is
    /// outlined, and letting go there makes the two desks change places.
    func headerDragged(_ s: DeskSession, to pt: NSPoint, dropped: Bool) {
        guard slots.count > 1, let from = slotIndex(of: s) else { return }
        let over = deskSplit.cell(at: pt).flatMap { $0 == from ? nil : $0 }
        guard dropped else { deskSplit.dropTarget = over; return }
        deskSplit.dropTarget = nil
        guard let to = over else { return }
        let keyDesk = slots[keySlot].session
        slots.swapAt(from, to)
        keySlot = slots.firstIndex { $0.session === keyDesk } ?? keySlot
        deskSplit.set(slots.map(\.view))
        refreshTabs(sidebar.status)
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

    /// The names the tab row is built from, in the desk list's order.
    func tabRowNames() -> [String] {
        let current = waitingName ?? visible?.desk.name ?? snapDesk
        let running = Set(sidebar.status.filter { $0.value.running }.map(\.key))
        return DeskTabs.list(desks, current: current, running: running, onScreen: onScreen.map(\.desk.name))
    }

    /// The focus outline on whichever desk has the keys, when there are several.
    func syncPairFocus() {
        let many = slots.count > 1
        for (k, sl) in slots.enumerated() { sl.session?.setPair(many, key: k == keySlot, beside: many) }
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
    var snapshotting: Set<String> = []

    /// Changes: what the desk on screen changed in its folder, to read and
    /// comment on.
    @objc func openChanges() {
        if changes.isOpen { changes.close(); return }
        guard let name = waitingName ?? visible?.desk.name, let d = desks.first(where: { $0.name == name }) else { NSSound.beep(); return }
        changes.open(over: window, desk: d.name, folder: d.resolvedCwd, turnBase: sessions[d.name]?.turnBase)
    }

    /// Needs You: the desks stopped on a question, to answer from one place.
    @objc func openFeed() { feed.toggle(over: window) }

    // MARK: - Drip, in the notch

    let drip = DripWindow()
    let ask = AssistantPanel()
    private(set) var mainClosed = false
    func watchMainWindow() {
        for (n, closed) in [(NSWindow.willCloseNotification, true), (NSWindow.didBecomeKeyNotification, false)] {
            NotificationCenter.default.addObserver(forName: n, object: window, queue: nil) { [weak self] _ in self?.mainClosed = closed }
        }
    }
    let askKey = GlobalKey()

    /// The shortcut and his name, from Settings. Never in a snapshot.
    func applyAssistant() {
        ask.name = Assistant.cleanName(ui.assistantName)
        ask.end()
        guard ui.assistantOn, !CommandLine.arguments.contains("--snapshot") else { askKey.set(nil) {}; return }
        if !askKey.set(GlobalKey.choice(ui.assistantKey), { [weak self] in self?.ask.toggle() }) {
            notifier.notice(id: "assistant.key", title: "\(GlobalKey.choice(ui.assistantKey).title) is taken", body: "Another app has that shortcut. Pick another in Settings, Agents, or click him.")
        }
    }
    var companion = Companion()

    /// Never in a snapshot: it would sit over the real notch.
    func applyDrip() {
        if ui.dripOn && !CommandLine.arguments.contains("--snapshot") { drip.show() } else { drip.hide() }
    }

    /// To the desk he's reacting to; otherwise just to Coldfall.
    func dripClicked() {
        drip.closeCards()
        // With nothing waiting, clicking him is asking him.
        if ui.assistantOn, companion.mood != .needs { ask.toggle(); return }
        comeForward()
        if let d = companion.desk { showDesk(named: d) }
    }

    /// Coldfall in front, wherever it was.
    func comeForward() {
        // Hidden or minimized, it comes back first.
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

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
        } + Notice.all().compactMap { n in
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

    // MARK: - an agent with no desk yet (NewAgents)

    var newAgents: [NewAgents.Found] = []
    var newAgentsBusy = false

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

    // MARK: - the Claude setup check (SetupCheck)

    var setupBusy = false
    /// First asked about two minutes in, clear of everything a launch does.
    var setupLast = Date().addingTimeInterval(-480)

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

    // MARK: - "wrap up?" (WrapNote)

    /// Desks with the note up, and how often each was summarised this week.
    var wrapNotes: [String: Int] = [:]
    let wrapReader = WrapNote.Reader()
    var wrapBusy = false
    /// First looked at a minute in, clear of everything a launch does.
    var wrapLast = Date().addingTimeInterval(-540)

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

    // MARK: - helper agents (Helpers)

    var helperReaders: [String: Helpers.Reader] = [:]
    var helperLists: [String: [Helpers.Helper]] = [:]
    var helpersWindows: [String: HelpersWindow] = [:]
    var helpersBusy = false

    /// Every couple of seconds: the helpers of each Claude desk on screen, or
    /// with its helpers window open, read in the background, never twice at once.
    func readHelpers() {
        guard !helpersBusy else { return }
        var names = Set(slots.compactMap { $0.session?.desk }.filter { $0.runtime == "claude" }.map(\.name))
        if let v = visible, v.desk.runtime == "claude" { names.insert(v.desk.name) }
        names.formUnion(helpersWindows.keys)
        names.formUnion(deskWindows.keys.filter { sessions[$0]?.desk.runtime == "claude" })
        if activityShowing { names.formUnion(sessions.filter { $0.value.started && $0.value.desk.runtime == "claude" }.map(\.key)) }
        names = names.filter { sessions[$0]?.started == true || helpersWindows[$0] != nil }
        // Desks no longer looked at: their button goes, their reader is let go.
        for n in helperLists.keys where !names.contains(n) {
            helperLists.removeValue(forKey: n); helperReaders.removeValue(forKey: n)
            sessions[n]?.setHelpers(nil, working: false)
        }
        guard !names.isEmpty else { return }
        helpersBusy = true
        let readers = Dictionary(uniqueKeysWithValues: names.map { n in (n, helperReaders[n] ?? Helpers.Reader()) })
        for (n, r) in readers { helperReaders[n] = r }
        // Claude knows a renamed desk by the name its conversation has.
        let titles = Dictionary(desks.map { ($0.name, Reopen.title(of: $0)) }, uniquingKeysWith: { a, _ in a })
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var got: [String: [Helpers.Helper]] = [:]
            let live = Helpers.sessions()
            for (n, r) in readers {
                guard let s = live[titles[n] ?? n] else { got[n] = []; continue }
                got[n] = r.read(folder: Helpers.folder(session: s.id, cwd: s.cwd))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.helpersBusy = false
                let now = Date().timeIntervalSince1970
                for (n, hs) in got {
                    self.helperLists[n] = hs
                    self.sessions[n]?.setHelpers(Helpers.label(hs, now: now), working: hs.contains { $0.working(now: now) })
                    self.helpersWindows[n]?.update(hs, now: now)
                }
            }
        }
    }

    /// A desk's helpers window, opened or brought forward.
    func showHelpers(_ desk: String) {
        let w = helpersWindows[desk] ?? HelpersWindow(desk: desk)
        w.onClose = { [weak self] in self?.helpersWindows.removeValue(forKey: desk) }
        helpersWindows[desk] = w
        w.update(helperLists[desk] ?? [])
        if w.window?.isVisible != true { w.window?.center() }
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
        readHelpers()
    }

    // MARK: - Antigravity's and Codex's quota (QuotaProbe)

    var quotaBusy = false
    /// First asked half a minute in, once the login shell's PATH is known.
    var quotaLast = Date().addingTimeInterval(-570)
    /// Asks each installed CLI for its quota every ten minutes, in the
    /// background, never twice at once; the meter reads the files it saves.
    func probeQuota() {
        guard !CommandLine.arguments.contains("--snapshot"), !quotaBusy, Date().timeIntervalSince(quotaLast) >= 600 else { return }
        quotaBusy = true
        quotaLast = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            QuotaProbe.refresh()
            DispatchQueue.main.async { self?.quotaBusy = false }
        }
    }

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
    /// What Needs You shows: alerts for desks still listed, not dismissed.
    var prShown: [PRWatch.Alert] {
        guard ui.watchPRs else { return [] }
        return PRWatch.shown(prAlerts, dismissed: ui.prDismissed).filter { a in desks.contains { $0.name == a.desk && !$0.hidden } }
    }

    /// One pass over running desks' folders, in the background, never two at once.
    func checkPullRequests(force: Bool = false) {
        guard ui.watchPRs, !prBusy, force || Date().timeIntervalSince(prLast) >= PRWatch.every else { return }
        let running = Set(sessions.filter { $0.value.started }.keys)
        let targets = PRWatch.targets(desks.filter { !$0.hidden }
                                          .map { ($0.name, $0.resolvedCwd) }, running: running)
        prLast = Date()
        guard !targets.isEmpty else { prAlerts = []; return }
        prBusy = true
        DispatchQueue.global(qos: .utility).async {
            var found: [PRWatch.Alert] = []
            for t in targets {
                if let p = PullRequest.fetch(folder: t.folder), let a = PRWatch.alert(desk: t.desk, pr: p) { found.append(a) }
            }
            DispatchQueue.main.async {
                self.prBusy = false
                guard self.ui.watchPRs else { self.prAlerts = []; return }
                self.prAlerts = found
                let kept = PRWatch.prune(self.ui.prDismissed, alerts: found)
                if kept != self.ui.prDismissed { self.ui.prDismissed = kept; self.ui.save() }
                for a in self.prShown where self.prBannered[a.desk] != a.key {
                    self.prBannered[a.desk] = a.key
                    if self.ui.notifyDesks { self.notifier.notice(id: "pr." + a.desk, title: "\(a.desk): \(a.headline)", body: a.pr.title) }
                }
                self.prBannered = self.prBannered.filter { b in found.contains { $0.desk == b.key } }
            }
        }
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

    /// Desks above the tree, or the tree above the desks. Persisted.
    /// The simple window has no tree: the desks fill the rail.
    func applyRailOrder() {
        rail.arrangedSubviews.forEach { rail.removeArrangedSubview($0); $0.removeFromSuperview() }
        if ui.simple {
            rail.addArrangedSubview(deskScroll)
        } else if ui.treeOnTop {
            rail.addArrangedSubview(tree); rail.addArrangedSubview(deskScroll)
        } else {
            rail.addArrangedSubview(deskScroll); rail.addArrangedSubview(tree)
        }
        // Re-seated views keep their old frames until the split view lays
        // them out again, which it doesn't do on its own: cmd-T swapped the
        // order and nothing on screen moved.
        rail.adjustSubviews()
        rail.needsDisplay = true
    }

    @objc func toggleTreePosition() {
        ui.treeOnTop.toggle(); ui.save()
        applyRailOrder()
        fitRail()
    }

    func toggleGroup(_ g: String) {
        if sidebar.collapsed.contains(g) { sidebar.collapsed.remove(g) } else { sidebar.collapsed.insert(g) }
        ui.collapsed = Array(sidebar.collapsed); ui.save()
        sidebar.build(desks: desks)
    }

    /// Renaming writes back to the config, so the change survives a restart.
    func renameGroup(_ g: String) {
        let a = NSAlert()
        a.messageText = "Rename group"
        a.informativeText = "Renames it in ~/.config/coldfall/desks.toml."
        a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.stringValue = g
        a.accessoryView = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let new = f.stringValue.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != g else { return }

        if let text = try? String(contentsOfFile: DeskConfig.path, encoding: .utf8) {
            let updated = text.replacingOccurrences(of: "group = \"\(g)\"", with: "group = \"\(new)\"")
            try? updated.write(toFile: DeskConfig.path, atomically: true, encoding: .utf8)
        }
        for i in desks.indices where desks[i].group == g { desks[i].group = new }
        if sidebar.collapsed.remove(g) != nil { sidebar.collapsed.insert(new) }
        ui.collapsed = Array(sidebar.collapsed); ui.save()
        sidebar.build(desks: desks)
    }

    // MARK: - the reader: a pane by default, its own window when popped out

    var readerWindow: NSWindow?
    private let readerWindowBox = NSView()

    /// Pin a view to every edge of a container.
    private func mount(_ v: NSView, in box: NSView) {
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
    private var readerWidth: CGFloat = 0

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

    // MARK: - quick open (cmd-P)

    /// A look at a running desk over the current one (see PeekPanel).
    func peekDesk(_ i: Int) {
        guard desks.indices.contains(i), let s = sessions[desks[i].name], s.started, s !== visible else { return }
        s.notePeeked()
        peek.open(over: window, desk: desks[i].name, session: s)
    }

    @objc func openPalette() {
        if palette.isOpen { palette.close(); return }
        let root = visible?.desk.resolvedCwd ?? NSHomeDirectory()
        palette.open(over: window, desks: desks, root: root)
    }

    /// ⌘⇧P: quick open already asking for commands.
    @objc func openCommands() {
        if palette.isOpen { palette.close(); return }
        let root = visible?.desk.resolvedCwd ?? NSHomeDirectory()
        palette.open(over: window, desks: desks, root: root, query: "> ")
    }

    /// The tabs and the pane headers follow the desk on screen.
    func updateTermHeader() {
        visible?.refreshHeaders()
        refreshTabs(sidebar.status)
    }

    /// The desk in a --snapshot, which starts no session to be visible.
    var snapDesk: String?

    /// The tab row: every running desk, and any desk on screen.
    func refreshTabs(_ status: [String: DeskStatus]) {
        let current = waitingName ?? visible?.desk.name ?? snapDesk
        let running = Set(status.filter { $0.value.running }.map(\.key))
        let names = DeskTabs.list(desks, current: current, running: running, onScreen: onScreen.map(\.desk.name))
        var layout = ui.tabLayout
        // `--tab-groups` (with --snapshot): a made-up arrangement, to look at.
        if CommandLine.arguments.contains("--snapshot"), CommandLine.arguments.contains("--tab-groups") {
            layout = TabLayout()
            if names.count >= 2 { layout.groups.append(TabGroup(name: "Classes", color: "teal", desks: Array(names.prefix(2)))) }
            if names.count >= 4 { layout.groups.append(TabGroup(name: "Clients", color: "purple", desks: Array(names.suffix(2)), collapsed: true)) }
        }
        let asking = Set(names.filter { Mark(status[$0] ?? DeskStatus()) == .needsYou })
        let items = layout.arrange(names, current: current, asking: asking)
        tabRow = TabLayout.tabs(items)
        let list: [TabBar.Entry] = items.compactMap { item in
            switch item {
            case .tab(let n, let g):
                guard let d = desks.first(where: { $0.name == n }) else { return nil }
                return .tab(TabBar.Tab(name: n, runtime: d.runtime, icon: d.icon, status: status[n] ?? DeskStatus(), color: d.color,
                                       group: g, groupColor: g.map { layout.groups[$0].color },
                                       inWindow: deskWindows[n] != nil))
            case .label(let g, let hidden):
                let group = layout.groups[g]
                return .label(TabBar.Label(group: g, name: group.name, color: group.color, collapsed: group.collapsed, hidden: hidden))
            }
        }
        tabs.set(list, current: current)
    }

    /// "+" on the tab row: this group's stopped desks, then a new shell desk.
    func tabPlusMenu() -> NSMenu {
        let m = NSMenu()
        let current = waitingName ?? visible?.desk.name
        let running = Set(sessions.filter { $0.value.started }.map(\.key))
        for n in DeskTabs.startable(desks, current: current, running: running) {
            guard let d = desks.first(where: { $0.name == n }) else { continue }
            let item = NSMenuItem(title: "Start \(n)", action: #selector(startFromTabs(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = n
            item.image = VendorIcon.image(runtime: d.runtime, icon: d.icon, size: 14)
            m.addItem(item)
        }
        if !m.items.isEmpty { m.addItem(.separator()) }
        let shell = NSMenuItem(title: "New Shell Desk", action: #selector(newShellDesk), keyEquivalent: "")
        shell.target = self
        m.addItem(shell)
        return m
    }

    @objc func startFromTabs(_ item: NSMenuItem) {
        guard let n = item.representedObject as? String, let i = deskIndex(n) else { return }
        show(i)
    }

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

MainActor.assumeIsolated {
    // Move state from the old Deskwork paths BEFORE anything else runs.
    //
    // It cannot live in applicationDidFinishLaunching: Controller's stored
    // properties (UIState among them) load the moment it is constructed, which
    // is earlier. Reading the new path before migration finds nothing, the
    // first save CREATES the new directory, and migration then sees two real
    // directories, reports a conflict and does nothing — so every desk the user
    // had would appear to be gone.
    for (path, outcome) in Migration.runAll() {
        switch outcome {
        case .migrated:        NSLog("Project Coldfall: moved \(path), left a link behind")
        case .conflict:        NSLog("Project Coldfall: both \(path) and its new home exist; left both alone")
        case .failed(let why): NSLog("Project Coldfall: migration problem: \(why)")
        case .nothing, .alreadyDone: break
        }
    }

    let app = NSApplication.shared
    // Before any window exists, so none of them is ever drawn in the wrong
    // appearance first and then repainted.
    Theme.applyGlobally()
    let c = Controller()
    app.delegate = c
    // A bare build gets no Dock icon: see DockIcon in the core.
    app.setActivationPolicy(DockIcon.shows(bundlePath: Bundle.main.bundlePath,
                                           env: ProcessInfo.processInfo.environment) ? .regular : .accessory)
    withExtendedLifetime(c) { app.run() }
}

extension Notification.Name {
    /// desks.toml was reloaded; open windows showing desks should refresh.
    static let coldfallDesksReloaded = Notification.Name("coldfallDesksReloaded")
    /// Settings changed something the controller keeps in ui.json.
    static let coldfallFreshStartChanged = Notification.Name("coldfallFreshStartChanged")
    static let coldfallKeepRunningChanged = Notification.Name("coldfallKeepRunningChanged")
    static let coldfallSleepChanged = Notification.Name("coldfallSleepChanged")
    static let coldfallTerminalChanged = Notification.Name("coldfallTerminalChanged")
    static let coldfallNotifyChanged = Notification.Name("coldfallNotifyChanged")
    static let coldfallFixCommandsChanged = Notification.Name("coldfallFixCommandsChanged")
    static let coldfallModelHintsChanged = Notification.Name("coldfallModelHintsChanged")
    static let coldfallSetupCheckChanged = Notification.Name("coldfallSetupCheckChanged")
    static let coldfallWatchPRsChanged = Notification.Name("coldfallWatchPRsChanged")
    static let coldfallMemoryHealChanged = Notification.Name("coldfallMemoryHealChanged")
    /// ["desk": name, "model": model or ""] from the usage window.
    static let coldfallSetDeskModel = Notification.Name("coldfallSetDeskModel")
    static let coldfallAssistantChanged = Notification.Name("coldfallAssistantChanged")
    static let coldfallDripChanged = Notification.Name("coldfallDripChanged")
    static let coldfallInboxChanged = Notification.Name("coldfallInboxChanged")
    static let coldfallPushChanged = Notification.Name("coldfallPushChanged")
    /// A desk's agent was launched afresh; the object is its DeskSession.
    static let coldfallDeskStarted = Notification.Name("coldfallDeskStarted")
    /// Tailscale answered: this Mac's name, or the inbox's https address, changed.
    static let coldfallInboxFacts = Notification.Name("coldfallInboxFacts")
    static let coldfallReopenSettings = Notification.Name("coldfallReopenSettings")
    /// Settings asked for the Remove Files dialog, which the controller owns.
    static let coldfallOpenUninstall = Notification.Name("coldfallOpenUninstall")
    static let coldfallConfirmStartChanged = Notification.Name("coldfallConfirmStartChanged")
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
