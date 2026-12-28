// Several desks on screen, and the tab row.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    var onScreen: [DeskSession] { slots.compactMap(\.session) }
    func slotIndex(of s: DeskSession) -> Int? { slots.firstIndex { $0.session === s } }
    /// The desk pane commands act on: the one with the keys.
    var activeSession: DeskSession? { visible }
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

    /// The tabs and the pane headers follow the desk on screen.
    func updateTermHeader() {
        visible?.refreshHeaders()
        refreshTabs(sidebar.status)
    }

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
}
