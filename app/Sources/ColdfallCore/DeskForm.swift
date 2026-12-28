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
    /// that name. Nil without a name. What the form doesn't show (agent,
    /// model, default, trimmed MCP servers) stays as it was.
    public func applied(to desks: [Desk]) -> [Desk]? {
        let n = deskName
        guard !n.isEmpty else { return nil }
        let at = desks.firstIndex { $0.name == n }
        var d = at.map { desks[$0] } ?? Desk(name: n)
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
