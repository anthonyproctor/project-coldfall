// Agents newly installed or updated, and what a desk has.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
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
}
