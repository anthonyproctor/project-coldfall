// Pictures of the window for `--snapshot`, with nothing started.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// True when this run is only for a picture.
    func renderSnapshot() -> Bool {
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
            // `--cards-demo`: the bar with cards waiting in Needs You.
            if CommandLine.arguments.contains("--cards-demo") { meter.setCards(2) }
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
                    // `--feed-decision [confirm|sending]`: plus made-up decisions (coldfall-cli decide), one part way through.
                    if let k = CommandLine.arguments.firstIndex(of: "--feed-decision"), let o = me.desks.first(where: { $0.runtime != "shell" }) {
                        let a = Decision.Item(id: "a", desk: o.name, question: "Which account should the $1,200 come from?",
                                              facts: ["Checking would drop to $840 before Friday's bills", "Savings has $9,300 and no transfer fee"],
                                              options: [.init(label: "Use checking", why: "Tight until Friday"), .init(label: "Use savings", why: "Nothing else is due from it"),
                                                        .init(label: "Wait until Friday", why: "The bill is due the 4th")], best: 1)
                        let b = Decision.Item(id: "b", desk: o.name, question: "Send the reply to Sam?", facts: ["Sam asked twice since Monday"],
                                              options: [.init(label: "Send it", why: "The dates are confirmed", confirm: "To: Sam\n\nSaturday works. We'll be there at 10 and bring the ladder."),
                                                        .init(label: "Leave it")], best: 0)
                        let next = k + 1 < CommandLine.arguments.count ? CommandLine.arguments[k + 1] : ""
                        list.insert(FeedPanel.Item(desk: o.name, runtime: o.runtime, icon: o.icon, reason: a.question, prompt: nil, tail: "x", unread: "",
                                                   decision: .init(item: a, state: next == "sending" ? .sending(1) : .asking)), at: 0)
                        list.insert(FeedPanel.Item(desk: o.name, runtime: o.runtime, icon: o.icon, reason: b.question, prompt: nil, tail: "x", unread: "",
                                                   decision: .init(item: b, state: next == "confirm" ? .confirming(0) : .asking)), at: 1)
                    }
                    // `--feed-keep`: plus a made-up correction to keep as a rule (coldfall-cli keep).
                    if CommandLine.arguments.contains("--feed-keep"), let o = me.desks.first(where: { $0.runtime != "shell" }) {
                        let k = KeptRules.card(.init(text: "Never set a deadline in a week with a holiday in it.", said: "don't set deadlines in holiday weeks"), desk: o.name, id: "k")
                        list.insert(FeedPanel.Item(desk: o.name, runtime: o.runtime, icon: o.icon, reason: k.question, prompt: nil, tail: "x", unread: "", decision: .init(item: k)), at: 0)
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
                    // `--settings-desk shell`: with that desk picked.
                    if let d = CommandLine.arguments.firstIndex(of: "--settings-desk"), d + 1 < CommandLine.arguments.count {
                        sw.select(desk: CommandLine.arguments[d + 1])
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
            return true
        }
        return false
    }
}
