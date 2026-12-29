import Foundation

/// The desk form in Settings, as typed: what it shows for a desk, and what it
/// changes in the desk list.
///
/// Here rather than in the window because each rule below was once a bug:
/// - A plain terminal's runtime, "shell", wasn't in the menu, so the starter
///   desk showed a blank one.
/// - A blank menu was read as claude, so changing only that desk's folder
///   turned it into a Claude desk.
/// - Save wrote the list without what was typed in the form, and closed.
public struct DeskForm: Equatable {
    public var name = "", group = "", cwd = "", command = "", account = "", budget = ""
    /// Nil when nothing is picked: the desk keeps the runtime it has.
    public var runtime: String?

    /// What the runtime menu offers. "shell" is a plain terminal.
    public static let runtimes = ["claude", "codex", "antigravity", "copilot", "grok", "ollama", "shell"]

    /// The menu for a desk: a runtime it doesn't list (one written by hand in
    /// desks.toml) is added, so the menu can show it and an edit keeps it.
    public static func menu(for runtime: String?) -> [String] {
        guard let r = runtime, !r.isEmpty, !runtimes.contains(r) else { return runtimes }
        return runtimes + [r]
    }

    public init() {}

    public init(_ d: Desk) {
        name = d.name; group = d.group ?? ""; cwd = d.cwd ?? ""; command = d.command ?? ""
        account = d.account ?? ""; runtime = d.runtime
        budget = d.budget.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    /// The desk this form is about, as it will be saved. Empty: it has no name yet.
    public var deskName: String { name.trimmingCharacters(in: .whitespaces) }

    /// `desks` with this form's desk changed, or added when there is none by
    /// that name. With `renaming`, that desk is the one changed, and takes the
    /// form's name. Nil without a name, or when renaming to one that's taken.
    /// What the form doesn't show (agent, model, default, trimmed MCP
    /// servers) stays as it was.
    public func applied(to desks: [Desk], renaming old: String? = nil) -> [Desk]? {
        let n = deskName
        guard !n.isEmpty else { return nil }
        if let old, old != n, desks.contains(where: { $0.name == n }) { return nil }
        let at = desks.firstIndex { $0.name == old ?? n }
        var d = at.map { desks[$0] } ?? Desk(name: n)
        d.name = n
        d.group = group.isEmpty ? nil : group
        d.cwd = cwd.isEmpty ? nil : cwd
        d.command = command.isEmpty ? nil : command
        if let r = runtime, !r.isEmpty { d.runtime = r }
        let acct = account.trimmingCharacters(in: .whitespaces)
        d.account = acct.isEmpty || d.runtime != "claude" ? nil : acct
        let cap = Double(budget.replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces))
        d.budget = cap.flatMap { $0 > 0 ? $0 : nil }
        var out = desks
        if let i = at { out[i] = d } else { out.append(d) }
        return out
    }
}

/// Desks renamed in Settings and not saved yet, by the name each has in
/// desks.toml. Said outright rather than worked out from the two lists
/// (`DeskSync.renames`): a desk renamed and moved to another folder in one
/// save reads there as one desk gone and another added, which ends it.
public struct DeskRenames: Equatable {
    /// Every desk in desks.toml when the list was read.
    private let saved: [String]
    /// Saved name -> new name.
    public private(set) var map: [String: String] = [:]

    public init(saved: [Desk] = []) { self.saved = saved.map(\.name) }

    private func savedName(of n: String) -> String { map.first { $0.value == n }?.key ?? n }

    /// Why `old` can't become `new`, or nil when it can. A name another saved
    /// desk had is refused until that's saved: the desk may still be running under it.
    public func problem(_ old: String, to new: String, in desks: [Desk]) -> String? {
        if let why = DeskName.problem(new, existing: desks.map(\.name), current: old) { return why }
        let own = savedName(of: old)
        guard saved.contains(where: { $0 != own && $0.lowercased() == new.lowercased() }) else { return nil }
        return "\(new) is still a desk in desks.toml. Save first, then use its name."
    }

    /// Renamed twice counts once, from the saved name; back again, not at all.
    public mutating func note(_ old: String, to new: String) {
        let own = savedName(of: old)
        map[own] = own == new || !saved.contains(own) ? nil : new
    }
}
