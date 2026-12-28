// The desk list: order, groups, pins, colours, hidden desks.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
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
}
