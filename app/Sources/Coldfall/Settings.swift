import AppKit
import ColdfallCore

/// Settings, so nobody has to hand-edit TOML to use this.
///
/// Three things people need to change: which desks exist, which CLIs Coldfall
/// found, and where agent mail lives. Writing the config back out keeps the file
/// as the source of truth — you can still edit it by hand, and this never
/// silently owns it.
final class SettingsWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    /// Saved, with the desks that were renamed: old name -> new name.
    var onSaved: (([String: String]) -> Void)?
    /// A theme, mode or font chosen in Appearance: the app writes it to
    /// desks.toml and repaints everything at once.
    var onTheme: ((DeskConfig.ThemeSettings) -> Void)?
    private var themeCards: [ThemeCard] = []
    private let themeMode = NSSegmentedControl(labels: ["System", "Light", "Dark"], trackingMode: .selectOne, target: nil, action: nil)
    private let themeAbout = NSTextField(wrappingLabelWithString: "")
    private var desks: [Desk] = []
    private let table = NSTableView()
    private let name = NSTextField(), group = NSTextField()
    private let cwd = NSTextField(), command = NSTextField()
    private let account = NSTextField()
    private let budget = NSTextField()
    private let runtime = NSPopUpButton()
    private let themeFont = NSTextField()
    private let themeSize = NSTextField()
    private var editing: Int?
    /// desks.toml as it was when this window loaded it, and whether the
    /// desk list here has been edited since.
    private var openedWith: String?
    private var dirty = false
    /// The desk form as last filled in or applied. Different from what it
    /// shows now: something was typed that isn't in the list yet.
    private var filled = DeskForm()
    private var unsaved: Bool { dirty || form != filled }
    private var renames = DeskRenames()
    private var projectDir = FileManager.default.currentDirectoryPath
    private let discoveredStack = NSStackView()
    private let hostsStack = NSStackView()
    /// Machines on the Tailscale network, read once when Settings opens.
    private var tailnet: [TailnetMachine] = []

    convenience init(projectDir: String = FileManager.default.currentDirectoryPath) {
        // Never taller than the screen it opens on.
        let vis = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(860, vis.width - 40),
                                             height: min(600, vis.height - 60)),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.contentMinSize = NSSize(width: 700, height: 420)
        w.backgroundColor = Theme.ui.editor
        self.init(window: w)
        w.title = "Project Coldfall Settings"
        self.projectDir = projectDir
        desks = DeskConfig.load()
        renames = DeskRenames(saved: desks)
        openedWith = DeskSync.snapshot()
        build()
        // Edited elsewhere while this is open: with nothing changed here,
        // just show the new list.
        reloadObserver = NotificationCenter.default.addObserver(forName: .coldfallDesksReloaded, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.unsaved else { return }
            self.reloadFromDisk()
        }
        w.center()
    }

    /// Settings is made afresh each time it opens; each one takes its
    /// observer with it rather than leaving it registered for good.
    private var reloadObserver: NSObjectProtocol?
    deinit {
        if let o = reloadObserver { NotificationCenter.default.removeObserver(o) }
    }

    private func caps(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: TextStyle.sentence(s))
        l.font = .systemFont(ofSize: 12, weight: .medium); l.textColor = .secondaryLabelColor
        return l
    }
    private func note(_ s: String, width: CGFloat = 520) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: 12); l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = width
        return l
    }
    private func field(_ f: NSTextField, _ ph: String) -> NSView {
        f.placeholderString = ph
        f.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        oneLine(f)
        return f
    }

    /// Scroll sideways as you type. A field wraps by default: a long path went
    /// on to a second line, out of sight below the first.
    private func oneLine(_ f: NSTextField) {
        f.cell?.usesSingleLineMode = true; f.cell?.isScrollable = true
    }

    private func build() {
        guard let c = window?.contentView else { return }

        for col in [("name", "Desk", 110), ("group", "Group", 130),
                    ("how", "Runs", 420)] {
            let t = NSTableColumn(identifier: .init(col.0))
            t.title = col.1; t.width = CGFloat(col.2)
            table.addTableColumn(t)
        }
        table.dataSource = self; table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        let tScroll = NSScrollView(); tScroll.documentView = table
        tScroll.hasVerticalScroller = true; tScroll.borderType = .bezelBorder
        tScroll.translatesAutoresizingMaskIntoConstraints = false

        runtime.addItems(withTitles: DeskForm.runtimes)
        filled = form
        let form = NSStackView(views: [
            caps("DESK"),
            field(name, "name, e.g. api"),
            field(group, "group (optional), e.g. work"),
            caps("RUNTIME"), runtime,
            field(cwd, "working directory, e.g. ~/src/api"),
            field(account, "account, e.g. ~/.claude-second"),
            field(budget, "weekly budget in dollars (optional), e.g. 50"),
            note("Optional, Claude only: the folder of a second Claude login. The first start asks you to sign in; "
               + "after that it stays on that account.", width: 350),
            caps("OR RUN THIS VERBATIM"),
            field(command, "command (optional) — overrides runtime"),
            note("Leave command empty to launch the runtime's own CLI. Use it when you "
               + "already have a wrapper script that handles resume-vs-new.", width: 350),
        ])
        form.orientation = .vertical; form.alignment = .leading; form.spacing = 6

        // Appearance belongs here, not only in a TOML file. "Where do I go to
        // change the theme" having no answer but "edit a config file" is a
        // wrong answer for the thing a user looks at all day.
        // Appearance: pick by looking, applied at once.
        let t = DeskConfig.themeSettings()
        let mode = (t.mode ?? "dark").lowercased()
        themeMode.selectedSegment = mode == "system" ? 0 : (mode == "light" ? 1 : 2)
        themeMode.target = self; themeMode.action = #selector(themeChanged)
        let showDark = mode == "dark" || (mode == "system" && Theme.systemIsDark)
        let chosen = Themes.family(t.palette).id
        themeCards = Themes.all.map { f in
            let card = ThemeCard(f, dark: showDark)
            card.isChosen = f.id == chosen
            card.onPick = { [weak self] f in self?.pickTheme(f) }
            return card
        }
        var rows: [NSView] = []
        for i in stride(from: 0, to: themeCards.count, by: 3) {
            let r = NSStackView(views: Array(themeCards[i..<min(i + 3, themeCards.count)]))
            r.orientation = .horizontal; r.spacing = 14; r.alignment = .top
            rows.append(r)
        }
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical; grid.alignment = .leading; grid.spacing = 14
        themeFont.stringValue = t.font ?? Theme.defaultFont
        themeFont.placeholderString = "font, e.g. JetBrains Mono"
        themeSize.stringValue = String(t.size ?? 14)
        themeSize.placeholderString = "size"
        for f in [themeFont, themeSize] { f.font = .systemFont(ofSize: 12); f.target = self; f.action = #selector(themeChanged); oneLine(f) }
        themeSize.widthAnchor.constraint(equalToConstant: 60).isActive = true
        themeFont.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let fontRow = NSStackView(views: [themeFont, themeSize])
        fontRow.orientation = .horizontal; fontRow.spacing = 8
        themeAbout.font = .systemFont(ofSize: 12); themeAbout.textColor = .secondaryLabelColor
        themeAbout.preferredMaxLayoutWidth = 620
        describeTheme(Themes.family(t.palette))
        let themeBlock = NSStackView(views: [
            caps("THEME"), grid, themeAbout,
            caps("LIGHT OR DARK"), themeMode,
            note("System follows the Mac, switching at sunset if the Mac does. A theme that is dark only stays dark."),
            caps("TERMINAL FONT"), fontRow,
            note("Press Return to apply. A font that isn't installed falls back to the next one that is. "
               + "The window, every desk and the phone page change together."),
        ])
        themeBlock.orientation = .vertical; themeBlock.alignment = .leading; themeBlock.spacing = 8

        let addBtn = NSButton(title: "Add / Update", target: self, action: #selector(addOrUpdate))
        let delBtn = NSButton(title: "Remove", target: self, action: #selector(remove))
        let saveBtn = NSButton(title: "Save to desks.toml", target: self, action: #selector(save))
        saveBtn.keyEquivalent = "\r"
        [addBtn, delBtn, saveBtn].forEach { $0.bezelStyle = .rounded }
        let btns = NSStackView(views: [addBtn, delBtn, NSView(), saveBtn])
        btns.orientation = .horizontal; btns.spacing = 8

        // What Coldfall actually found, and what it can guarantee.
        var rtLines: [NSView] = [caps("RUNTIMES DETECTED")]
        for rt in Bridge.known {
            let p = DeskConfig.which(rt.bin)
            let l = NSTextField(labelWithString: (p != nil ? "✓  " : "✗  ") + rt.name
                + (p != nil ? (rt.readOnlyEnforced ? "   read-only enforced" : "   read-only not enforced") : "   not installed"))
            l.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            l.textColor = p != nil ? .labelColor : .tertiaryLabelColor
            rtLines.append(l)
            // Not installed: how to install it, right there.
            if p == nil, let v = VendorInstall.of(rt.name) {
                let cmd = NSTextField(labelWithString: v.command)
                cmd.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
                cmd.textColor = .secondaryLabelColor
                cmd.isSelectable = true
                let row = NSStackView(views: [cmd, CopyButton(text: v.command)])
                row.orientation = .horizontal; row.spacing = 6
                row.edgeInsets = NSEdgeInsets(top: 0, left: 22, bottom: 0, right: 0)
                rtLines.append(row)
            }
        }
        let sleepPop = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in Hibernate.choices {
            sleepPop.addItem(withTitle: Hibernate.label(m))
            sleepPop.lastItem?.tag = m
        }
        sleepPop.selectItem(withTag: UIState.load().sleepIdleMinutes)
        sleepPop.target = self; sleepPop.action = #selector(pickSleep(_:))
        rtLines.append(contentsOf: [
            caps("IDLE DESKS"), sleepPop,
            note("Sleeps a desk that has finished, been read, and sat untouched this long. Its memory "
               + "comes back, its row shows a moon, and opening it picks the conversation up. Never one "
               + "that's working, asking or on screen. Jobs the agent left running end with it.", width: 350)
        ] as [NSView])
        let memSleep = NSButton(checkboxWithTitle: "Put idle desks to sleep",
                                target: self, action: #selector(toggleMemorySleep(_:)))
        memSleep.state = UIState.load().memorySleep ? .on : .off
        let memLeft = NSButton(checkboxWithTitle: "End what a stopped desk left running",
                               target: self, action: #selector(toggleMemoryLeftovers(_:)))
        memLeft.state = UIState.load().memoryLeftovers ? .on : .off
        rtLines.append(contentsOf: [
            caps("WHEN MEMORY RUNS OUT"), memSleep, memLeft,
            note("Only after three minutes almost out (the meter's Mac reading in red), one step a minute, "
               + "biggest first: an emulator or browser a stopped desk left behind, then a desk that has "
               + "finished and sat untouched five minutes, the same desks the idle sleep above would choose. "
               + "Never a desk that's working, asking or on screen, and never another app. Each step "
               + "is a card in Needs You saying what was done.", width: 350)
        ] as [NSView])
        rtLines.append(caps("LIVE PLAN LIMITS"))
        let limitsBtn = NSButton(title: Limits.recorderInstalled ? "Claude recorder installed ✓" : "Turn on live limits for Claude",
                                 target: self, action: #selector(installLimits))
        limitsBtn.bezelStyle = .rounded
        limitsBtn.isEnabled = !Limits.recorderInstalled
        rtLines.append(limitsBtn)
        // Each other Claude account has its own statusline, so its own recorder.
        for a in ClaudeAccount.used(by: desks) {
            let on = Limits.recorderInstalled(for: a)
            let b = NSButton(title: on ? "\(a.vendor) recorder installed ✓" : "Turn on live limits for \(a.vendor)",
                             target: self, action: #selector(installAccountLimits(_:)))
            b.bezelStyle = .rounded
            b.identifier = NSUserInterfaceItemIdentifier(a.folder)
            b.isEnabled = !on
            rtLines.append(b)
        }
        var seen: [String] = []
        for l in Limits.all() {
            var t = "✓  \(l.vendor)"
            if let w = l.weekPct { t += String(format: "  week %.0f%%", w) }
            if let p = l.planType { t += "  (\(p))" }
            seen.append(t)
        }
        let live = NSTextField(labelWithString: seen.isEmpty ? "no live limits yet" : seen.joined(separator: "\n"))
        live.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        rtLines.append(live)
        rtLines.append(note("Codex writes its quota into its own session log, so it needs nothing. "
            + "Claude tells only its statusline, so the button above installs a recorder as that "
            + "statusline — any statusline you already have keeps working, the recorder chains to it. "
            + "Any other tool can join by writing ~/.local/share/coldfall/limits/<vendor>.json."))
        let rulesSwitch = NSButton(checkboxWithTitle: "Give desks the rules you kept", target: self, action: #selector(toggleKeptRules(_:)))
        rulesSwitch.state = KeptRules.isInstalled ? .on : .off
        let rulesNote = note("For Claude desks. When you correct a desk, it can ask in Needs You whether to keep that as a rule, for "
            + "itself or for every desk. Coldfall saves the ones you keep in ~/.config/coldfall/rules.md, yours to edit, and gives a "
            + "desk its own each time it starts. Adds a small hook to Claude Code that only reads that file.")
        rtLines.append(caps("RULES YOU KEEP"))
        rtLines.append(rulesSwitch)
        rtLines.append(rulesNote)
        rtLines.append(caps("DESKS IN THE SAME FOLDER"))
        let guardSwitch = NSButton(checkboxWithTitle: "Warn a desk before it edits a file another desk just changed",
                                   target: self, action: #selector(toggleEditGuard(_:)))
        guardSwitch.state = EditGuard.isInstalled ? .on : .off
        rtLines.append(guardSwitch)
        rtLines.append(note("For Claude desks. When another desk changed a file in the last half hour, the agent is "
            + "stopped once with a note naming that desk and asking it to look at what changed first; its next "
            + "try goes through. Adds a small hook to Claude Code that writes one line per edit to a file on "
            + "this Mac and sends nothing anywhere. Desks pick it up the next time they start. "
            + "Folders a desk owns are in ~/.config/coldfall/owners.toml: another desk editing there is told "
            + "once for each file. Change a line there to hand a folder to another desk."))
        rtLines.append(caps("KNOWING WHEN A DESK IS DONE"))
        let doneOn = DoneSignal.isInstalled
        let doneBtn = NSButton(title: doneOn ? "Agents report when they're done ✓" : "Let agents say when they're done",
                               target: self, action: #selector(toggleDoneHooks(_:)))
        doneBtn.bezelStyle = .rounded
        doneBtn.toolTip = "Adds a small hook to Claude Code (and Codex, if it's here) that notes when a desk's agent "
            + "finishes or needs you, so a desk turns green on the agent's word instead of a guess from its output. "
            + "It writes one line to a file on this Mac and sends nothing anywhere. Click again to remove it."
        rtLines.append(doneBtn)
        if !doneOn {
            let note = NSTextField(wrappingLabelWithString:
                "Without it, a desk turns green when its output stops, which can be fooled by a repaint.")
            note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
            rtLines.append(note)
        }
        let notifySwitch = NSButton(checkboxWithTitle: "Tell me when a desk needs me or finishes",
                                    target: self, action: #selector(toggleNotify(_:)))
        notifySwitch.state = UIState.load().notifyDesks ? .on : .off
        rtLines.append(notifySwitch)
        rtLines.append(note("Only on the agent's own word, so only with the hook above, and only for a desk "
            + "you aren't looking at. A notification when Coldfall is in the background; a sound when it's "
            + "in front. Click the notification to go to the desk. A desk stopped on a question shows "
            + "orange in the list until you answer it."))
        let prSwitch = NSButton(checkboxWithTitle: "Tell me when a desk's pull request fails a check",
                                target: self, action: #selector(toggleWatchPRs(_:)))
        prSwitch.state = UIState.load().watchPRs ? .on : .off
        rtLines.append(prSwitch)
        rtLines.append(note("Or when a review asks for changes. Every five minutes Coldfall runs your own gh "
            + "(gh pr view) in each running desk's folder and puts a card in Needs You, with the failing checks "
            + "to send to the desk. Nothing else is sent, and nothing runs while it's off."))
        let setupSwitch = NSButton(checkboxWithTitle: "Check my Claude setup when Claude Code updates",
                                   target: self, action: #selector(toggleSetupCheck(_:)))
        setupSwitch.state = UIState.load().setup.on ? .on : .off
        rtLines.append(setupSwitch)
        rtLines.append(note("And once a day. It looks for settings that didn't move to a new model, desks that keep losing "
            + "details, hooks whose script is missing, a memory index too long to load, and release notes about "
            + "things you use. A card in Needs You says what it found. It only reads files on this Mac: no tokens, "
            + "nothing sent, nothing changed."))
        let dripSwitch = NSButton(checkboxWithTitle: "Show Soot, the yeti, in the notch (beta)",
                                  target: self, action: #selector(toggleDrip(_:)))
        dripSwitch.state = UIState.load().dripOn ? .on : .off
        rtLines.append(dripSwitch)
        rtLines.append(note("A little black abominable snowman who lives by the camera on a Mac with a notch. He stomps about while "
            + "desks work, throws his arms up when one finishes, hangs from the notch when one is waiting on a question, "
            + "and sleeps when nothing runs. Point at him to see your desks and answer a question there; click him to go to the desk he's reacting to."))
        let a = UIState.load()
        askSwitch.setButtonType(.switch); askSwitch.title = "Ask him things from any app"
        askSwitch.state = a.assistantOn ? .on : .off
        askKeys.addItems(withTitles: GlobalKey.choices.map(\.title))
        askKeys.selectItem(withTitle: GlobalKey.choice(a.assistantKey).title)
        askName.stringValue = a.assistantName
        askName.widthAnchor.constraint(equalToConstant: 130).isActive = true
        askSwitch.target = self; askKeys.target = self; askName.target = self
        askSwitch.action = #selector(assistantChanged); askKeys.action = #selector(assistantChanged); askName.action = #selector(assistantChanged)
        let knows = NSButton(title: "What He Knows…", target: self, action: #selector(editAssistantNotes))
        knows.bezelStyle = .rounded
        let askRow = NSStackView(views: [NSTextField(labelWithString: "Shortcut"), askKeys, NSTextField(labelWithString: "His name"), askName, knows])
        askRow.spacing = 8
        rtLines.append(askSwitch); rtLines.append(askRow)
        rtLines.append(note("Press the shortcut anywhere, type a question, and the answer comes up at the top of the screen. He looks in your "
            + "desks and their notes, and in the calendar, mail and files your Claude account is connected to. He can only look: he has no way to send, "
            + "write or change anything, and never opens key files. Each question uses your Claude plan, and nothing is saved. "
            + "Press Return after changing the name. What He Knows is a file for telling him about you and where things are."))
        rtLines.append(caps("AGENTS FOUND ON DISK"))
        discoveredStack.orientation = .vertical
        discoveredStack.alignment = .leading
        discoveredStack.spacing = 3
        rtLines.append(discoveredStack)
        rtLines.append(note("Agent definitions already in .claude/agents or .github/agents that "
            + "have no desk yet. Adding one creates a desk that launches the vendor's own CLI "
            + "with that agent."))
        refreshDiscovered()

        rtLines.append(caps("SSH HOSTS"))
        hostsStack.orientation = .vertical
        hostsStack.alignment = .leading
        hostsStack.spacing = 3
        rtLines.append(hostsStack)
        rtLines.append(note("Hosts from ~/.ssh/config with no desk yet, then machines on your "
            + "Tailscale network. A remote box is exactly what a desk is for — it holds state "
            + "between visits. A config host connects by alias, so ssh applies your identity "
            + "files and jump hosts; a Tailscale machine connects by its name as the user you "
            + "are here, which you can change in the desk's command."))
        loadTailnet()
        refreshHosts()

        rtLines.append(caps("AGENT MAIL"))
        let box = Mailbox.load()
        rtLines.append(note("Threads are appended to \((box.dir as NSString).abbreviatingWithTildeInPath)."
            + " Using the built-in handoff."
            + (box.runner != nil ? " The runner = line in bridge.toml is ignored." : "")))

        var updLines: [NSView] = []
        #if COLDFALL_GHOSTTY
        let termPop = NSPopUpButton(frame: .zero, pullsDown: false)
        termPop.addItem(withTitle: "Classic (SwiftTerm)"); termPop.lastItem?.representedObject = "classic"
        termPop.addItem(withTitle: "Ghostty (new)"); termPop.lastItem?.representedObject = "ghostty"
        termPop.selectItem(at: UIState.load().terminal == "ghostty" ? 1 : 0)
        termPop.target = self; termPop.action = #selector(pickTerminal(_:))
        updLines += [caps("TERMINAL"), termPop,
            note("Which terminal draws a desk you start from now on; desks already running keep the one they "
               + "have. Ghostty's is faster and draws more of what agents send. A Ghostty desk always runs "
               + "through Coldfall's holder, so quitting asks whether to keep it running, and a shell split "
               + "beside it shows no activity mark. If anything looks wrong, switch back and restart the desk.",
                 width: 350)]
        #endif
        let fixSwitch = NSButton(checkboxWithTitle: "Suggest a fix when a shell command fails",
                                 target: self, action: #selector(toggleFixCommands(_:)))
        fixSwitch.state = UIState.load().fixCommands ? .on : .off
        updLines += [caps("SHELL"), fixSwitch,
            note("Mistype gti, cd into a folder spelled wrong, or forget mkdir -p, and the fix shows at the foot "
               + "of the pane: Tab puts it on the line for you to check and run, any other key puts it away. "
               + "Rules on this Mac only, nothing sent. Shells started from now on; zsh only.")]
        let hintSwitch = NSButton(checkboxWithTitle: "Suggest desks that could run on Sonnet",
                                  target: self, action: #selector(toggleModelHints(_:)))
        hintSwitch.state = UIState.load().modelHints ? .on : .off
        updLines += [caps("USAGE"), hintSwitch,
            note("Adds a list to the usage window's Where It Went: each desk on Opus or Fable, what the same work "
               + "would have cost on Sonnet, and a Use Sonnet button. Off by default: you pick which desks, and "
               + "the big model stays wherever quality matters.")]
        updLines.append(caps("UPDATES"))
        let upd = UpdateState.load()
        let updSwitch = NSButton(checkboxWithTitle: UpdateCheck.switchLabel, target: self,
                                 action: #selector(toggleUpdateCheck(_:)))
        updSwitch.state = upd.enabled ? .on : .off
        updLines.append(updSwitch)
        updLines.append(note(UpdateCheck.noticeBody.replacingOccurrences(
            of: " You can turn this off any time in Settings.", with: "")
            + " The server's code is in the repo under server/."))

        updLines.append(caps("INBOX FOR YOUR PHONE"))
        let inboxOn = UIState.load().inboxOn
        let inboxSwitch = NSButton(checkboxWithTitle: "Reach every desk from your phone or another computer",
                                   target: self, action: #selector(toggleInbox(_:)))
        inboxSwitch.state = inboxOn ? .on : .off
        updLines.append(inboxSwitch)
        updLines.append(note("A small page listing your desks: what each is doing, its screen, and a box to send it "
            + "a message, or keys to answer a question. Over Tailscale only, so just your own devices can reach it, "
            + "and only with the link below. Works for every desk, Codex ones too. Anyone with the link can type "
            + "into your desks: keep it to yourself, and use New Link if it gets out."))
        if inboxOn {
            if !Holder.portAnswers(Inbox.localPort) {
                let l = note("Coldfall couldn't open port \(Inbox.localPort) for the inbox, so the link wouldn't work. "
                    + "Another app may be using it; quit that, or turn the inbox off and on again.")
                l.textColor = .systemOrange
                updLines.append(l)
            } else if let ip = Inbox.tailscaleAddresses().first, let t = Inbox.token() {
                // Over Tailscale's HTTPS when that's set up: the link a phone
                // can keep as an app.
                let served = inboxServed()
                let link = (served?.url ?? "http://\(ip):\(Inbox.defaultPort)") + "/?t=\(t)"
                inboxLink = link
                let field = NSTextField(labelWithString: link)
                field.isSelectable = true
                field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                field.lineBreakMode = .byTruncatingMiddle
                field.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true
                let copy = NSButton(title: "Copy Link", target: self, action: #selector(copyInboxLink))
                copy.bezelStyle = .rounded
                let fresh = NSButton(title: "New Link", target: self, action: #selector(newInboxLink))
                fresh.bezelStyle = .rounded
                fresh.toolTip = "Makes a new secret. The old link stops working on every device."
                let row = NSStackView(views: [copy, fresh])
                row.spacing = 8
                updLines.append(field)
                updLines.append(row)
                if let qr = SettingsWindow.qr(link) {
                    let iv = NSImageView(image: qr)
                    iv.widthAnchor.constraint(equalToConstant: 132).isActive = true
                    iv.heightAnchor.constraint(equalToConstant: 132).isActive = true
                    updLines.append(iv)
                    updLines.append(note("Scan it with your phone's camera, on the same Tailscale account."))
                }
                if let served {
                    if served.funnel {
                        let l = note("Tailscale Funnel is on for this address, which puts it on the public internet. "
                            + "Coldfall refuses what comes in that way, but turn it off: run \"tailscale funnel reset\" in Terminal.")
                        l.textColor = .systemOrange
                        updLines.append(l)
                    }
                    updLines.append(note("This is the inbox over Tailscale's HTTPS, so a phone can keep it as an app. On an iPhone: "
                        + "open the link in Safari, tap Share, then Add to Home Screen. It opens from its icon from then on. "
                        + "If it asks for its link the first time, press Copy Link here and paste it on the phone."))
                } else {
                    updLines.append(note("To keep the inbox on your phone's Home Screen like an app, and get notifications there, "
                        + "it has to be served over HTTPS. Tailscale can do that. Run this once in Terminal, then press Check Again:"))
                    let cmd = Tailnet.serveCommand(port: Inbox.localPort)
                    serveCommand = cmd
                    let cf = NSTextField(labelWithString: cmd)
                    cf.isSelectable = true
                    cf.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                    cf.lineBreakMode = .byTruncatingMiddle
                    cf.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true
                    let copyCmd = NSButton(title: "Copy Command", target: self, action: #selector(copyServeCommand))
                    copyCmd.bezelStyle = .rounded
                    let again = NSButton(title: "Check Again", target: self, action: #selector(checkServed))
                    again.bezelStyle = .rounded
                    serveSay.font = .systemFont(ofSize: 11); serveSay.textColor = .secondaryLabelColor
                    let cmdRow = NSStackView(views: [copyCmd, again, serveSay])
                    cmdRow.spacing = 8
                    updLines.append(cf)
                    updLines.append(cmdRow)
                    updLines.append(note("Still only your own devices can reach it. One thing changes: Tailscale's certificate "
                        + "for this Mac is on public record, so the Mac's Tailscale name can be looked up by anyone. "
                        + "The page itself can't. Coldfall never runs this command for you."))
                }
                // Face ID: a passkey on the phone, so the link alone can't answer.
                let phones = PhoneKey.keys().count
                let faceLine: String
                if PhoneKey.pairing() {
                    faceLine = "Setting up a phone: open the inbox on it now (the https link) and tap Set up Face ID. "
                        + "Open for \(Int(PhoneKey.pairingLeft() / 60) + 1) more minutes."
                } else if phones > 0 {
                    faceLine = "Face ID: answering, sending or starting a desk from a phone asks for Face ID first, on "
                        + (phones == 1 ? "the phone" : "the \(phones) phones") + " set up for it. The link alone can't."
                } else {
                    faceLine = "Face ID: have the phone ask for Face ID before it answers a desk, so the link alone can't. "
                        + "Press Set Up a Phone, then open the inbox on the phone (the https link) within five minutes."
                }
                updLines.append(note(faceLine))
                let setUp = NSButton(title: "Set Up a Phone…", target: self, action: #selector(setUpPhoneKey))
                setUp.bezelStyle = .rounded
                var faceButtons: [NSView] = [setUp]
                if phones > 0 {
                    let forget = NSButton(title: "Forget Phones", target: self, action: #selector(forgetPhoneKeys))
                    forget.bezelStyle = .rounded
                    forget.toolTip = "Removes every phone's passkey. Answering from a phone stops asking for Face ID."
                    faceButtons.append(forget)
                }
                let faceRow = NSStackView(views: faceButtons)
                faceRow.spacing = 8
                updLines.append(faceRow)
                let pushSwitch = NSButton(checkboxWithTitle: "Notify my phone when a desk needs me or finishes",
                                          target: self, action: #selector(togglePush(_:)))
                pushSwitch.state = UIState.load().pushOn ? .on : .off
                updLines.append(pushSwitch)
                updLines.append(note("For a phone that has the inbox on its Home Screen and turned notifications on there. "
                    + "Sent once this Mac has gone untouched for two minutes, so not while you're sitting at it. "
                    + "It goes through the phone maker's notification service (Apple's for an iPhone), sealed so only "
                    + "the phone can read it, and it says only \"A desk needs you\" or \"A desk is done\": never which desk or why."))
                let count = WebPush.devices().count
                if count > 0 {
                    let forget = NSButton(title: "Forget Devices", target: self, action: #selector(forgetPushDevices))
                    forget.bezelStyle = .rounded
                    forget.toolTip = "No device gets notifications until it turns them on again from the inbox."
                    let said = NSTextField(labelWithString: count == 1 ? "1 device gets them." : "\(count) devices get them.")
                    said.font = .systemFont(ofSize: 11); said.textColor = .secondaryLabelColor
                    let row = NSStackView(views: [said, forget])
                    row.spacing = 8
                    updLines.append(row)
                }
            } else {
                let l = note("Tailscale isn't connected on this Mac, so the inbox has nowhere to listen. "
                    + "Open Tailscale and sign in; the link appears here.")
                l.textColor = .systemOrange
                updLines.append(l)
            }
        }

        updLines.append(caps("Family Connector"))   // a name: mixed case is kept
        updLines.append(note(SettingsWindow.connectorSummary?() ?? "Not running on this Mac."))
        let openConnector = NSButton(title: "Open Connector", target: self, action: #selector(openConnectorApp))
        openConnector.bezelStyle = .rounded
        updLines.append(openConnector)
        updLines.append(note("The Family Connector is its own app, for asking and answering the people close to you. "
            + "Coldfall shows what's waiting there in Needs You, can open a desk to draft a reply, and opens "
            + "Connector's Send window; it never sends, and it keeps none of it on disk. For a desk to draft, "
            + "let that desk in to Connector by its name too."))

        updLines.append(caps("SHORTCUTS"))
        let keysBtn = NSButton(title: "Edit Shortcuts…", target: self, action: #selector(editShortcuts))
        keysBtn.bezelStyle = .rounded
        updLines.append(keysBtn)
        updLines.append(note("Opens keys.json: a command's name, as ⌘⇧P shows it, to a shortcut such as "
            + "\u{201C}cmd+shift+k\u{201D}, or \u{201C}none\u{201D} to take one away. Coldfall applies it "
            + "the next time it comes to the front. A shortcut you give a command is taken from the one that had it."))
        if let map = KeyMap.load() {
            var problems = map.problems
            // Names checked against the menus as they are now.
            if let main = NSApp.mainMenu {
                var known = Set<String>()
                func walk(_ m: NSMenu) { for it in m.items { if let s = it.submenu { walk(s) } else { known.insert(KeyMap.normal(it.title)) } } }
                walk(main)
                for n in map.shortcuts.keys.sorted() where !known.contains(n) {
                    problems.append("No command called \u{201C}\(n)\u{201D}. ⌘⇧P lists them all.")
                }
            }
            for p in problems { let l = note(p); l.textColor = .systemOrange; updLines.append(l) }
        }

        // Leaving, kept here on purpose: findable by someone looking for it,
        // and nowhere near Quit.
        updLines.append(caps("REMOVE Project Coldfall"))
        let bye = NSButton(title: "Remove Project Coldfall's Files…", target: self, action: #selector(openUninstall))
        bye.bezelStyle = .rounded
        updLines.append(bye)
        updLines.append(note("Shows exactly what it would delete first, and deletes nothing until you confirm. "
            + "Your agents, their logins and conversations aren't touched."))

        // Four tabs instead of one column. The single column was taller than
        // a laptop screen, and the window could not be made to fit it.
        // Reopening lives with the desks it applies to.
        let freshSwitch = NSButton(checkboxWithTitle: "Offer a clean start when reopening a big conversation",
                                   target: self, action: #selector(toggleFreshStart(_:)))
        freshSwitch.state = UIState.load().offerFreshStart ? .on : .off
        let startSwitch = NSButton(checkboxWithTitle: "Show a Start button before starting a desk",
                                   target: self, action: #selector(toggleConfirmStart(_:)))
        startSwitch.state = UIState.load().confirmStart ? .on : .off
        let keepSwitch = NSButton(checkboxWithTitle: "Keep desks running when Coldfall quits",
                                  target: self, action: #selector(toggleKeepRunning(_:)))
        keepSwitch.state = UIState.load().keepDesksRunning ? .on : .off
        let reopen = NSStackView(views: [
            caps("WHEN COLDFALL QUITS"), keepSwitch,
            note("Desks you start from now on carry on working while Coldfall is closed or updating, "
               + "and come back when you open it. Each agent holds about 400 to 600 MB of memory meanwhile, "
               + "and quitting asks first. A restart of the Mac still ends them; Coldfall then offers "
               + "to start them again. One desk can choose for itself with keep_running in desks.toml.", width: 350),
            caps("STARTING DESKS"), startSwitch,
            note("Picking a desk that isn't running shows it with a Start button, so a stray click "
               + "starts nothing. Off, a click starts it straight away.", width: 350),
            caps("REOPENING DESKS"), freshSwitch,
            note("When a conversation of 150K tokens or more has sat for an hour, opening its desk asks "
               + "whether to pick up where you left off or start clean. Off, every desk always picks up "
               + "where it left off. To switch one desk on its own, right-click it.", width: 350),
        ])
        reopen.orientation = .vertical; reopen.alignment = .leading; reopen.spacing = 6
        let deskSide = NSStackView(views: [form, reopen, btns])
        deskSide.orientation = .vertical; deskSide.alignment = .leading; deskSide.spacing = 10
        let desksTab = NSStackView(views: [tScroll, deskSide])
        desksTab.orientation = .horizontal; desksTab.alignment = .top; desksTab.spacing = 16
        deskSide.widthAnchor.constraint(equalToConstant: 350).isActive = true
        tScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true

        let tabs = NSTabView()
        tabs.translatesAutoresizingMaskIntoConstraints = false
        for (title, content, scrolls) in [("Desks", desksTab as NSView, false),
                                          ("Appearance", column([themeBlock]), true),
                                          ("Agents", column(rtLines), true),
                                          ("General", column(updLines), true)] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = pad(content, scrolls: scrolls)
            tabs.addTabViewItem(item)
        }
        self.tabs = tabs
        c.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: c.topAnchor, constant: 8),
            tabs.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -12),
            tabs.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 12),
            tabs.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -12),
        ])
    }

    private(set) var tabs: NSTabView?

    /// A vertical run of settings, as wide as a note.
    private func column(_ views: [NSView]) -> NSView {
        let s = NSStackView(views: views)
        s.orientation = .vertical; s.alignment = .leading; s.spacing = 10
        return s
    }

    /// Inset a tab's content, and let it scroll when it is taller than the
    /// window rather than running off the bottom of the screen.
    private func pad(_ content: NSView, scrolls: Bool) -> NSView {
        let box = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        guard scrolls else {
            box.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
                content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
                content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
                content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            ])
            return box
        }
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: box.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            content.topAnchor.constraint(equalTo: doc.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -16),
            content.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -20),
        ])
        return box
    }

    /// Pick a desk in the list, for a snapshot of its form.
    func select(desk n: String) {
        guard let i = desks.firstIndex(where: { $0.name == n }) else { return }
        table.selectRowIndexes([i], byExtendingSelection: false)
    }

    func numberOfRows(in t: NSTableView) -> Int { desks.count }

    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let d = desks[row]
        let s: String
        switch col?.identifier.rawValue {
        case "name":  s = d.name
        case "group": s = d.group ?? "—"
        default:      s = d.command ?? (d.agent.map { "\(d.vendorLabel) --agent \($0)" } ?? d.vendorLabel)
        }
        let l = NSTextField(labelWithString: s)
        l.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        l.lineBreakMode = .byTruncatingMiddle
        l.isBordered = false; l.drawsBackground = false
        return l
    }

    func tableViewSelectionDidChange(_ n: Notification) {
        let r = table.selectedRow
        guard desks.indices.contains(r) else { return }
        editing = r
        fill(DeskForm(desks[r]))
    }

    /// The desk form, as its fields read now.
    private var form: DeskForm {
        var f = DeskForm()
        f.name = name.stringValue; f.group = group.stringValue; f.cwd = cwd.stringValue
        f.command = command.stringValue; f.account = account.stringValue; f.budget = budget.stringValue
        f.runtime = runtime.titleOfSelectedItem
        return f
    }

    private func fill(_ f: DeskForm) {
        name.stringValue = f.name; group.stringValue = f.group; cwd.stringValue = f.cwd
        command.stringValue = f.command; account.stringValue = f.account; budget.stringValue = f.budget
        runtime.removeAllItems()
        runtime.addItems(withTitles: DeskForm.menu(for: f.runtime))
        if let r = f.runtime { runtime.selectItem(withTitle: r) }
        filled = form
    }

    /// Only agents without a desk are worth showing; the rest is noise.
    private func refreshDiscovered() {
        discoveredStack.subviews.forEach { $0.removeFromSuperview() }
        let found = Discovery.undeskedAgents(in: projectDir, desks: desks)
        if found.isEmpty {
            let l = NSTextField(labelWithString: "every agent already has a desk")
            l.font = .systemFont(ofSize: 11); l.textColor = .tertiaryLabelColor
            discoveredStack.addArrangedSubview(l)
            return
        }
        for a in found.prefix(20) {
            let b = NSButton(title: "＋  \(a.name)   \(a.runtime)", target: self,
                             action: #selector(addDiscovered(_:)))
            b.bezelStyle = .inline
            b.isBordered = false
            b.alignment = .left
            b.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            b.contentTintColor = .controlAccentColor
            b.toolTip = a.blurb + "\n\n" + a.path
            b.identifier = NSUserInterfaceItemIdentifier(a.name + "\u{1}" + a.runtime)
            discoveredStack.addArrangedSubview(b)
        }
    }

    @objc private func addDiscovered(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let parts = id.split(separator: "\u{1}").map(String.init)
        guard parts.count == 2,
              let a = Discovery.agents(in: projectDir).first(where: { $0.name == parts[0] && $0.runtime == parts[1] })
        else { return }
        desks.append(Discovery.desk(from: a, cwd: projectDir))
        dirty = true
        table.reloadData()
        refreshDiscovered()
    }

    /// Ask Tailscale which machines there are, off the main thread, and list
    /// them when it answers. A picture never asks: it would put the real
    /// machines' names in it. `--tailnet file.json` gives a picture made-up ones.
    private func loadTailnet() {
        let args = CommandLine.arguments
        if let k = args.firstIndex(of: "--tailnet"), k + 1 < args.count {
            tailnet = (try? Data(contentsOf: URL(fileURLWithPath: args[k + 1]))).map(Tailnet.parse) ?? []
            return
        }
        if args.contains("--snapshot") { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Tailnet.machines()
            DispatchQueue.main.async {
                guard let self, found != self.tailnet else { return }
                self.tailnet = found
                self.refreshHosts()
            }
        }
    }

    private func refreshHosts() {
        hostsStack.subviews.forEach { $0.removeFromSuperview() }
        let found = SSHHosts.undesked(desks: desks)
        let machines = Tailnet.undesked(tailnet, desks: desks, ssh: SSHHosts.all())
        if found.isEmpty && machines.isEmpty {
            let l = NSTextField(labelWithString:
                SSHHosts.all().isEmpty && tailnet.isEmpty ? "no ~/.ssh/config hosts found" : "every host already has a desk")
            l.font = .systemFont(ofSize: 11); l.textColor = .tertiaryLabelColor
            hostsStack.addArrangedSubview(l)
            return
        }
        for h in found.prefix(20) {
            hostsStack.addArrangedSubview(hostButton("\(h.alias)   \(h.blurb)", tip: h.command, id: h.alias,
                                                     action: #selector(addHost(_:))))
        }
        for m in machines.prefix(20) {
            // An offline machine can still be given a desk; it just reads quieter.
            hostsStack.addArrangedSubview(hostButton("\(m.name)   \(m.blurb)", tip: m.command, id: m.target,
                                                     action: #selector(addMachine(_:)), quiet: !m.online))
        }
    }

    private func hostButton(_ text: String, tip: String, id: String, action: Selector, quiet: Bool = false) -> NSButton {
        let b = NSButton(title: "＋  " + text, target: self, action: action)
        b.bezelStyle = .inline; b.isBordered = false; b.alignment = .left
        b.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        b.contentTintColor = quiet ? .secondaryLabelColor : .controlAccentColor
        b.toolTip = tip
        b.identifier = NSUserInterfaceItemIdentifier(id)
        return b
    }

    @objc private func addHost(_ sender: NSButton) {
        guard let alias = sender.identifier?.rawValue,
              let h = SSHHosts.all().first(where: { $0.alias == alias }) else { return }
        desks.append(SSHHosts.desk(from: h))
        dirty = true
        table.reloadData(); refreshHosts()
    }

    /// What the Family Connector looks like from here, set by the app.
    static var connectorSummary: (() -> String)?

    @objc private func openConnectorApp() { ConnectorWatch.open(nil) }

    @objc private func addMachine(_ sender: NSButton) {
        guard let target = sender.identifier?.rawValue,
              let m = tailnet.first(where: { $0.target == target }) else { return }
        desks.append(Tailnet.desk(from: m))
        dirty = true
        table.reloadData(); refreshHosts()
    }

    @objc private func addOrUpdate() { applyForm() }

    /// Put what the form says into the desk list. A picked desk whose name was
    /// changed is asked about: it could be a rename, or a new desk typed over
    /// it. False, with the name field ready to type in, when it has no name,
    /// one that can't be used, or the question was cancelled.
    @discardableResult
    private func applyForm() -> Bool {
        let new = form.deskName
        var renaming: String?
        if !new.isEmpty, new != filled.name, desks.contains(where: { $0.name == filled.name }) {
            let old = filled.name
            if let why = renames.problem(old, to: new, in: desks) {
                let no = NSAlert(); no.messageText = "Not saved"; no.informativeText = why; no.runModal()
                window?.makeFirstResponder(name)
                return false
            }
            let a = NSAlert()
            a.messageText = "Rename \(old) to \(new), or add a new desk?"
            a.informativeText = "Renaming keeps everything else about the desk, and it carries on if it's running. "
                + "A new desk is added beside \(old), which stays as it was."
            a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Add New Desk"); a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: renaming = old
            case .alertSecondButtonReturn: break
            default: window?.makeFirstResponder(name); return false
            }
        }
        guard let next = form.applied(to: desks, renaming: renaming) else {
            NSSound.beep()
            window?.makeFirstResponder(name)
            return false
        }
        if let old = renaming { renames.note(old, to: new) }
        desks = next
        filled = form
        dirty = true
        table.reloadData()
        return true
    }

    @objc private func toggleConfirmStart(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallConfirmStartChanged, object: sender.state == .on)
    }

    @objc private func openUninstall() {
        NotificationCenter.default.post(name: .coldfallOpenUninstall, object: nil)
    }

    /// Open keys.json, starting one that changes nothing if there isn't one.
    @objc private func editShortcuts() {
        let p = KeyMap.path
        if !FileManager.default.fileExists(atPath: p) {
            try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent,
                                                     withIntermediateDirectories: true)
            try? "{\n  \"Run a Command…\": \"cmd+shift+p\"\n}\n".write(toFile: p, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: p))
    }

    private var inboxLink: String?
    private var serveCommand: String?
    private let serveSay = NSTextField(labelWithString: "")

    /// This Mac's name on the tailnet and the inbox's https address, as the
    /// app last heard them from Tailscale; and a way to ask again.
    static var inboxFacts: (() -> (name: String?, served: Tailnet.Served?))?
    static var refreshInboxFacts: (() -> Void)?

    /// A picture never asks Tailscale (the real name would be in it):
    /// `--inbox-https demo.example.ts.net` gives it a made-up address.
    private func inboxServed() -> Tailnet.Served? {
        let args = CommandLine.arguments
        if let k = args.firstIndex(of: "--inbox-https"), k + 1 < args.count {
            return Tailnet.Served(url: "https://" + args[k + 1], host: args[k + 1], funnel: args.contains("--inbox-funnel"))
        }
        return SettingsWindow.inboxFacts?().served
    }

    /// Whether Settings can be rebuilt without dropping unsaved desk edits.
    var canRebuild: Bool { !unsaved }

    @objc private func copyServeCommand() {
        guard let c = serveCommand else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(c, forType: .string)
    }

    /// Ask Tailscale again. If it now serves the inbox, the app says so and
    /// this tab is rebuilt with the https link; if not, say that.
    @objc private func checkServed() {
        serveSay.stringValue = "Checking…"
        SettingsWindow.refreshInboxFacts?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.serveSay.stringValue = "Not yet: Tailscale isn't serving the inbox."
        }
    }

    @objc private func togglePush(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallPushChanged, object: sender.state == .on)
    }

    @objc private func forgetPushDevices() {
        WebPush.removeAll()
        rebuildForInbox()
    }

    /// Settings is built once; to show the link (or take it away), open it
    /// again on this tab. Not with unsaved desk edits, which that would drop.
    private func rebuildForInbox() {
        guard !unsaved else { return }
        // A moment for the listener to open its port, so the check above
        // sees it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NotificationCenter.default.post(name: .coldfallReopenSettings, object: "General")
        }
    }

    @objc private func toggleInbox(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallInboxChanged, object: sender.state == .on)
        rebuildForInbox()
    }

    @objc private func setUpPhoneKey() {
        PhoneKey.openPairing()
        rebuildForInbox()
    }

    @objc private func forgetPhoneKeys() {
        let a = NSAlert()
        a.messageText = "Forget every phone's Face ID?"
        a.informativeText = "Answering from a phone stops asking for Face ID, so the inbox link alone can answer again. "
            + "You can set a phone up again afterwards."
        a.addButton(withTitle: "Forget Phones")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        PhoneKey.forgetAll()
        rebuildForInbox()
    }

    @objc private func copyInboxLink() {
        guard let l = inboxLink else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        // Marked as a secret and as passing (clipboard managers that honour
        // these don't keep it), and taken off again in a minute if it is
        // still the last thing copied.
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        pb.declareTypes([.string, concealed, transient], owner: nil)
        pb.setString(l, forType: .string)
        pb.setString(l, forType: concealed)
        pb.setString("", forType: transient)
        let copied = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if NSPasteboard.general.changeCount == copied { NSPasteboard.general.clearContents() }
        }
    }

    @objc private func newInboxLink() {
        _ = Inbox.resetToken()
        NotificationCenter.default.post(name: .coldfallInboxChanged, object: nil)
        rebuildForInbox()
    }

    /// A QR code for the link, drawn crisp.
    static func qr(_ text: String) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return nil }
        let rep = NSCIImageRep(ciImage: img)
        let ns = NSImage(size: rep.size)
        ns.addRepresentation(rep)
        return ns
    }

    private let askSwitch = NSButton(), askKeys = NSPopUpButton(), askName = NSTextField()
    @objc private func assistantChanged() {
        let key = GlobalKey.choices.first { $0.title == askKeys.titleOfSelectedItem }?.id ?? GlobalKey.choices[0].id
        askName.stringValue = Assistant.cleanName(askName.stringValue)
        NotificationCenter.default.post(name: .coldfallAssistantChanged, object: (on: askSwitch.state == .on, key: key, name: askName.stringValue))
    }
    /// Open what he is told about you, starting one if there isn't one.
    @objc private func editAssistantNotes() {
        let p = Assistant.notesPath
        if !FileManager.default.fileExists(atPath: p) {
            try? "Who you are, where you live, and where things are kept, a line each. For example:\n- I'm in Denver. My notes are in ~/notes.\n".write(toFile: p, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: p))
    }

    @objc private func toggleDrip(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallDripChanged, object: sender.state == .on)
    }
    @objc private func toggleMemorySleep(_ b: NSButton) {
        NotificationCenter.default.post(name: .coldfallMemoryHealChanged, object: ["sleep": b.state == .on])
    }
    @objc private func toggleMemoryLeftovers(_ b: NSButton) {
        NotificationCenter.default.post(name: .coldfallMemoryHealChanged, object: ["leftovers": b.state == .on])
    }
    @objc private func toggleSetupCheck(_ b: NSButton) {
        NotificationCenter.default.post(name: .coldfallSetupCheckChanged, object: b.state == .on)
    }
    @objc private func toggleWatchPRs(_ b: NSButton) {
        NotificationCenter.default.post(name: .coldfallWatchPRsChanged, object: b.state == .on)
    }
    @objc private func toggleModelHints(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallModelHintsChanged, object: sender.state == .on)
    }
    @objc private func toggleFixCommands(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallFixCommandsChanged, object: sender.state == .on)
    }
    @objc private func toggleNotify(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallNotifyChanged, object: sender.state == .on)
    }

    @objc private func pickTerminal(_ sender: NSPopUpButton) {
        NotificationCenter.default.post(name: .coldfallTerminalChanged, object: sender.selectedItem?.representedObject as? String ?? "classic")
    }

    @objc private func pickSleep(_ sender: NSPopUpButton) {
        NotificationCenter.default.post(name: .coldfallSleepChanged, object: sender.selectedTag())
    }

    @objc private func toggleKeepRunning(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallKeepRunningChanged, object: sender.state == .on)
    }

    @objc private func toggleFreshStart(_ sender: NSButton) {
        NotificationCenter.default.post(name: .coldfallFreshStartChanged, object: sender.state == .on)
    }

    @objc private func toggleUpdateCheck(_ sender: NSButton) {
        var s = UpdateState.load()
        s.enabled = sender.state == .on
        s.noticeShown = true        // they have plainly seen it now
        s.save()
    }

    @objc private func installAccountLimits(_ sender: NSButton) {
        guard let f = sender.identifier?.rawValue, let a = ClaudeAccount(folder: f) else { return }
        let msg = Limits.installRecorder(for: a)
        let al = NSAlert(); al.messageText = "Live plan limits for \(a.vendor)"; al.informativeText = msg
        al.runModal()
    }

    @objc private func toggleDoneHooks(_ sender: NSButton) {
        let on = DoneSignal.isInstalled
        let lines = on ? DoneSignal.uninstall(desks: desks) : DoneSignal.install(desks: desks)
        let a = NSAlert()
        a.messageText = on ? "Agents no longer report when they're done" : "Agents now report when they're done"
        a.informativeText = (lines.isEmpty ? "Nothing to change." : lines.joined(separator: "\n\n"))
            + (on ? "" : "\n\nDesks already running pick it up the next time they start.")
        a.runModal()
        sender.title = DoneSignal.isInstalled ? "Agents report when they're done ✓" : "Let agents say when they're done"
    }

    @objc private func toggleEditGuard(_ sender: NSButton) {
        let on = EditGuard.isInstalled
        let lines = on ? EditGuard.uninstall(desks: desks) : EditGuard.install(desks: desks)
        let a = NSAlert()
        a.messageText = on ? "Desks no longer warn about each other's edits" : "Desks now warn before editing another desk's file"
        a.informativeText = (lines.isEmpty ? "Nothing to change." : lines.joined(separator: "\n\n"))
            + (on ? "" : "\n\nDesks already running pick it up the next time they start.")
        a.runModal()
        sender.state = EditGuard.isInstalled ? .on : .off
    }

    @objc private func toggleKeptRules(_ sender: NSButton) {
        let on = KeptRules.isInstalled
        let lines = on ? KeptRules.uninstall(desks: desks) : KeptRules.install(desks: desks)
        let a = NSAlert()
        a.messageText = on ? "Desks no longer get the rules you kept" : "Desks now get the rules you kept"
        a.informativeText = (lines.isEmpty ? "Nothing to change." : lines.joined(separator: "\n\n"))
            + (on ? "\n\nThe rules themselves are still in rules.md." : "\n\nDesks already running pick it up the next time they start.")
        a.runModal()
        sender.state = KeptRules.isInstalled ? .on : .off
    }

    @objc private func installLimits() {
        let msg = Limits.installRecorder()
        let a = NSAlert(); a.messageText = "Live plan limits"; a.informativeText = msg
        a.runModal()
    }

    @objc private func remove() {
        guard desks.indices.contains(table.selectedRow) else { return }
        desks.remove(at: table.selectedRow)
        dirty = true
        filled = form       // still showing the removed desk: Save must not add it back
        table.reloadData()
        refreshDiscovered(); refreshHosts()
    }

    private func reloadFromDisk() {
        desks = DeskConfig.load()
        renames = DeskRenames(saved: desks)
        openedWith = DeskSync.snapshot()
        dirty = false
        table.reloadData()
        // The form too, or it would still show the desk as it was.
        fill(desks.first { $0.name == form.deskName }.map(DeskForm.init) ?? DeskForm())
    }

    /// What the chosen theme is, where its colours come from, and what to
    /// install for the typeface it was drawn for.
    private func describeTheme(_ f: Themes.Family) {
        var s = f.blurb
        if let c = f.credit { s += " " + c }
        if let font = f.font, NSFont(name: font, size: 12) == nil {
            s += " It's drawn for \(font), which isn't installed, so the terminal keeps its font. "
                + "It's free from IBM (brew install --cask font-ibm-plex-mono)."
        }
        themeAbout.stringValue = s
    }

    private func pickTheme(_ f: Themes.Family) {
        for c in themeCards { c.isChosen = c.family.id == f.id }
        describeTheme(f)
        var t = DeskConfig.themeSettings()
        t.palette = f.id
        applyTheme(t)
    }

    @objc private func themeChanged() {
        var t = DeskConfig.themeSettings()
        t.mode = ["system", "light", "dark"][max(0, themeMode.selectedSegment)]
        let font = themeFont.stringValue.trimmingCharacters(in: .whitespaces)
        t.font = font.isEmpty ? nil : font
        t.size = Int(themeSize.stringValue).map { max(9, min(32, $0)) } ?? t.size
        applyTheme(t)
    }

    private func applyTheme(_ t: DeskConfig.ThemeSettings) {
        onTheme?(t)
        // Written by the app, and only its [theme] table changed: a desk
        // list being edited here still saves over it without a warning.
        openedWith = DeskSync.snapshot()
        restyle()
    }

    /// Repaint in the theme now in force: one picked here, or the Mac going
    /// light or dark while this is open.
    func restyle() {
        let t = DeskConfig.themeSettings()
        window?.backgroundColor = Theme.ui.editor
        let mode = (t.mode ?? "dark").lowercased()
        let dark = mode == "dark" || (mode == "system" && Theme.systemIsDark)
        let chosen = Themes.family(t.palette).id
        // Redrawn for the mode now in force.
        let fresh = themeCards.map { old -> ThemeCard in
            let c = ThemeCard(old.family, dark: dark)
            c.isChosen = old.family.id == chosen
            c.onPick = { [weak self] f in self?.pickTheme(f) }
            old.superview.flatMap { $0 as? NSStackView }.map { st in
                if let i = st.arrangedSubviews.firstIndex(of: old) { st.removeArrangedSubview(old); old.removeFromSuperview(); st.insertArrangedSubview(c, at: i) }
            }
            return c
        }
        themeCards = fresh
    }

    @objc private func save() {
        // Never write this window's list over an edit made while it was open.
        if let now = DeskSync.snapshot(), now != openedWith {
            let a = NSAlert()
            a.messageText = "desks.toml changed while Settings was open"
            a.informativeText = "Something else edited it, and saving now would undo that edit. "
                + "Reload Settings to see the current desks, then make your changes again."
            a.addButton(withTitle: "Reload Settings"); a.addButton(withTitle: "Cancel")
            if a.runModal() == .alertFirstButtonReturn { reloadFromDisk() }
            return
        }
        // What was typed counts without pressing Add / Update first. With no
        // name there is no desk to save it to, so stay open and say so.
        if form != filled, !applyForm() { return }
        // The theme goes out with the desks. Saving used to rebuild the file
        // from the desk list alone, which silently deleted [theme].
        // Appearance applies itself as it's chosen; this keeps it as it is.
        let t = DeskConfig.themeSettings()
        Theme.invalidate()
        defer { Theme.applyGlobally() }   // switching dark/light takes effect now, every window
        DeskConfig.write(desks, theme: t)
        onSaved?(renames.map)
        close()
    }
}
