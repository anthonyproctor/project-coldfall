// Starting up: the desk list, the window, what its parts call, the watchers.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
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
        if runGhosttyDemo() { return }
        #endif
        let firstRun = loadDesks()
        buildWindow()
        wireWindow()
        wireDeskList()
        observeSettings()
        wireDeskActions()

        // Set the appearance BEFORE showing: every semantic colour in the app
        // resolves off it, so flipping after the fact repaints everything.
        Theme.apply(to: window)
        for sl in slots { Theme.paint(sl.view, Theme.ui.sidebar) }
        Theme.paint(center, Theme.ui.sidebar)

        if renderSnapshot() { return }

        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installMenu()
        watchPaneClicks()
        runSelfTests()
        startWatching()
        let args = CommandLine.arguments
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
        launchedWindow = true
        if !openAtLaunch.isEmpty { showQuietly(openAtLaunch); openAtLaunch = [] }
        if firstRun { showWelcome() }
        // A snapshot never talks to the network.
        if !CommandLine.arguments.contains("--snapshot") {
            updates.onChange = { [weak self] v in self?.strip.setUpdate(v) }
            updates.start(firstRun: firstRun)
        }
    }

    #if COLDFALL_GHOSTTY
    /// The two Ghostty demos. True when one of them is what this run is for.
    private func runGhosttyDemo() -> Bool {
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
            return true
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
            return true
        }
        return false
    }
    #endif

    /// The desk list, and what a snapshot's flags change before anything is built.
    /// Returns whether this is a first run.
    private func loadDesks() -> Bool {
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
        return firstRun
    }

    /// The window and its columns.
    private func buildWindow() {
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
    }

    /// What the window's parts call back for.
    private func wireWindow() {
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
        PhoneKey.onAdded = { [weak self] in
            DispatchQueue.main.async {
                self?.notifier.notice(id: "phonekey", title: "A phone was added for Face ID",
                                      body: "It can now answer your desks. If that wasn't you, open Settings, General, and forget every phone.")
            }
        }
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
        feed.onDecision = { [weak self] id, p in self?.decide(id, p) }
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
    }

    /// What the desk list calls back for.
    private func wireDeskList() {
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
    }

    /// What Settings and other windows announce.
    private func observeSettings() {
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
    }

    /// What a desk's menu and dragging in the list call back for.
    private func wireDeskActions() {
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
        if !CommandLine.arguments.contains("--snapshot") { DoneSignal.refreshScript(); EditGuard.refreshScript(); KeptRules.refreshScript() }
        peek.onGo = { [weak self] d in
            guard let self, let i = self.deskIndex(d) else { return }
            self.show(i)
        }
        sidebar.onMoveDesk = { [weak self] i, d in self?.moveDesk(i, to: d) }
        sidebar.onMoveGroup = { [weak self] g, b in self?.moveGroup(g, before: b) }
        sidebar.onSortDesks = { [weak self] in self?.sortDesks() }
        sidebar.onJumpToWaiting = { [weak self] n in self?.showDesk(named: n) }
        sidebar.onClearWaiting = { [weak self] in self?.clearWaiting() }
    }

    /// Everything that runs on a timer, and what an update asks about running desks.
    private func startWatching() {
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
        SelfUpdate.keptDesks = { [weak self] in
            guard let k = Keeper.pid() else { return [] }
            return (self?.sessions.values.filter { $0.started && $0.isHeld && $0.desk.host == nil } ?? []).map(\.desk.name)
                .filter { Holder.heldPid(desk: $0).flatMap(LocalNetwork.responsible) == k }
        }
        SelfUpdate.heldDesks = { [weak self] in
            let kept = Set(SelfUpdate.keptDesks())
            let h = (self?.sessions.values.filter { $0.started && $0.isHeld && $0.desk.host == nil && !kept.contains($0.desk.name) } ?? []).map(\.desk)
            return (h.map(\.name), h.filter { $0.runtime != "shell" && ($0.resumesItself || $0.fresh != nil) }.map(\.name))
        }
        SelfUpdate.restartLater = { [weak self] names in
            self?.ui.restartAfterUpdate = names.isEmpty ? nil : LocalNetwork.Pending(desks: names, at: Date().timeIntervalSince1970)
            self?.ui.save()
        }
    }
}
