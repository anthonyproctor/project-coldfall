// The menu bar, its keys, and quick open.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    @objc func openPromptHelper() {
        if promptHelper == nil { promptHelper = PromptHelper() }
        promptHelper?.showWindow(nil)
        promptHelper?.window?.makeKeyAndOrderFront(nil)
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
        let kr = NSMenuItem(title: "Rules You Kept…", action: #selector(openKeptRules), keyEquivalent: "")
        kr.target = self
        deskMenu.addItem(kr)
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
}
