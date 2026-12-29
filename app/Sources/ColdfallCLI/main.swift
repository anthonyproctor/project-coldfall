// coldfall-cli — the core, headless.
//
// Two jobs. It proves ColdfallCore carries no UI dependency, because this
// binary links nothing but Foundation. And it gives a front end written in any
// language something to shell out to, so porting Coldfall does not mean
// reimplementing desk discovery, usage scanning or quota reading.
//
//   coldfall-cli desks            configured desks
//   coldfall-cli limits           remaining quota, per vendor
//   coldfall-cli usage [--days N] consumption by vendor and desk
//   coldfall-cli inventory <desk> a desk's MCP servers, hooks, skills, plugins
//   coldfall-cli formats          where everything lives on disk
//   coldfall-cli wake <desk> --from <desk> "message"   start a desk that is off, ask it, put it back
import Foundation
import ColdfallCore

// Same migration as the app, so the CLI never reads an empty new path first.
Migration.runAll()

func out(_ any: Any) {
    if let d = try? JSONSerialization.data(withJSONObject: any,
                                           options: [.prettyPrinted, .sortedKeys]),
       let s = String(data: d, encoding: .utf8) { print(s) }
}

/// One request to the running Coldfall and its answer, or a line saying why not.
func remote(_ r: RemoteOpen.Request, timeout: TimeInterval = 10) -> RemoteOpen.Answer? {
    guard RemoteOpen.status() != nil else { print("Project Coldfall isn't running. Open the app on the Mac first."); return nil }
    do { try RemoteOpen.submit(r) } catch { print("Couldn't reach Coldfall: \(error.localizedDescription)"); return nil }
    guard let a = RemoteOpen.wait(for: r, timeout: timeout) else {
        // Taken but not answered: it may have been acted on. Say so rather
        // than promise it wasn't, so nobody retries into a duplicate.
        print(RemoteOpen.taken(r)
              ? "Coldfall took the request but didn't answer within \(Int(timeout)) seconds. It may have gone through; check before trying again."
              : "Coldfall didn't get to it within \(Int(timeout)) seconds, so it was withdrawn. Nothing was done.")
        return nil
    }
    return a
}

/// Wait until `desk` has finished since `since`, needs you, or stops.
/// Prints what happened; returns the exit code.
func waitFor(_ desk: String, since: Double, timeout: TimeInterval) -> (code: Int32, result: RemoteOpen.WaitResult?) {
    let until = Date().addingTimeInterval(timeout)
    while Date() < until {
        guard let st = RemoteOpen.status() else { print("Project Coldfall isn't running."); return (1, nil) }
        guard let d = st.desks.first(where: { $0.name == desk }) else { print("There's no desk called \"\(desk)\"."); return (1, nil) }
        if let r = RemoteOpen.waitResult(d, since: since, now: Date().timeIntervalSince1970) {
            switch r {
            case .done(let guessed):
                print(guessed ? "\(desk) went quiet, so it's probably done (it doesn't report for itself)." : "\(desk) is done.")
                return (0, r)
            case .needsYou:
                print("\(desk) is waiting on a question for you. `coldfall-cli read \(desk)` shows it.")
                return (2, r)
            case .stopped:
                print("\(desk) isn't running.")
                return (1, r)
            }
        }
        Thread.sleep(forTimeInterval: 1)
    }
    print("\(desk) is still working after \(Int(timeout)) seconds. Nothing was interrupted.")
    return (3, nil)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first ?? "help" {

case "desks":
    out(DeskConfig.load().map { d -> [String: Any] in
        var o: [String: Any] = ["name": d.name, "runtime": d.runtime, "cwd": d.resolvedCwd]
        if let g = d.group { o["group"] = g }
        if let a = d.agent { o["agent"] = a }
        o["launch"] = d.startCommand
        if let h = d.host { o["host"] = h }
        return o
    })

case "menu":
    // The right-click menu for a desk, as data. Here because a context menu
    // cannot be captured in an offscreen snapshot, and its order and wording
    // are the part that matters.
    let name = args.count > 1 ? args[1] : nil
    let d = name.flatMap { n in DeskConfig.load().first { $0.name == n } } ?? Desk(name: "example")
    out(DeskMenu.items(runtime: d.runtime, running: true, hidden: d.hidden,
                       canReveal: d.agent != nil, canMakeDefault: !d.isDefault,
                       hasInventory: d.runtime != "shell", hasMcp: ["claude", "codex"].contains(d.runtime),
                       askResume: d.runtime == "claude" && d.freshCommand() != nil ? !d.alwaysResume : nil,
                       reviewMessages: d.runtime == "shell" ? nil : UIState.load().reviewMessages.contains(d.name),
                       pinned: d.hidden ? nil : d.pinned,
                       inWindow: d.hidden ? nil : UIState.load().deskWindows[d.name] != nil,
                       canPostTask: d.runtime != "shell" && d.host == nil,
                       sourcingTask: Sourcing.load().taken.contains { $0.desk == d.name })
        .map { e -> [String: Any] in
            var o: [String: Any] = ["action": e.action.rawValue, "title": e.title]
            if let s = e.subtitle { o["subtitle"] = s }
            if let s = e.symbol { o["symbol"] = s }
            if let c = e.checked { o["checked"] = c }
            o["tone"] = e.tone == .danger ? "danger" : (e.tone == .caution ? "caution" : "normal")
            return o
        })

case "tokenomics":
    // Where the week went, and what to change. The same reading the usage
    // panel shows, as data.
    var tdays = 7
    if let i = args.firstIndex(of: "--days"), args.count > i + 1, let n = Int(args[i + 1]) { tdays = n }
    let tsince = tdays == 7 ? Usage.weekStart() : Date().addingTimeInterval(-Double(tdays) * 86_400)
    let t = Tokenomics.scan(since: tsince, accounts: ClaudeAccount.known(), remote: RemoteHelper.mirrorRoots())
    var counts: [String: Int] = [:]
    for d in DeskConfig.load() where d.runtime != "shell" {
        let n = Inventory.of(d).mcp.filter { !$0.off }.count
        if n > 0 { counts[Reopen.title(of: d)] = n }
    }
    out([
        "since": ISO8601DateFormatter().string(from: tsince),
        "turns": t.all.turns,
        "freshPct": Int((t.freshShare * 100).rounded()),
        "cacheReadPct": Int((t.cacheReadShare * 100).rounded()),
        "usd": t.all.usd,
        "usdOnSonnetEstimate": t.savingsOnSonnet(),
        "modelMix": t.modelMix.map { ["model": $0.model, "pct": Int(($0.share * 100).rounded())] },
        "byDesk": t.byDesk.mapValues {
            ["turns": $0.turns, "perTurn": Int($0.perTurn), "usd": $0.usd, "floor": $0.floor,
             "toolTokens": $0.toolTotal, "subagents": $0.subagents,
             "output": $0.output, "byModel": $0.byModel]
        },
        "notes": t.notes(servers: counts, modelHints: UIState.load().modelHints).map {
            ["kind": $0.kind.rawValue, "finding": $0.finding, "advice": $0.advice, "measured": $0.measured]
        },
    ])

case "reopen":
    // What reopening each Claude desk would cost, and whether Coldfall would
    // ask before resuming it.
    let only = args.count > 1 ? args[1] : nil
    out(DeskConfig.load().filter { $0.runtime == "claude" && (only == nil || $0.name == only) }
        .compactMap { d -> [String: Any]? in
            guard let c = Reopen.counted(Reopen.claude(d)) else { return nil }
            var o: [String: Any] = ["desk": d.name, "tokens": c.tokens, "summaries": c.summaries,
                                    "lastUsed": Reopen.ago(c.lastUsed), "wouldAsk": Reopen.shouldAsk(c),
                                    "canStartFresh": d.freshCommand() != nil]
            if Reopen.shouldAsk(c) { o["question"] = Reopen.question(desk: d, c, wrappedAt: nil).body }
            return o
        })

case "versions":
    // Each installed agent's version, as Coldfall reads it to notice updates.
    // `--read`: beside the version a desk's choices were last read on.
    if args.contains("--read") {
        out(PromptCheck.rows(installed: AgentVersions.current(), read: UIState.load().choicesRead))
    } else {
        out(AgentVersions.current())
    }

case "limits":
    // --refresh asks agy and Codex first, as the app does every ten minutes.
    if args.contains("--refresh") { QuotaProbe.refresh() }
    out(Limits.all().map { l -> [String: Any] in
        var o: [String: Any] = ["vendor": l.vendor, "ageSeconds": Int(l.age)]
        if let w = l.liveWeekPct { o["weekPct"] = w }
        if let r = l.weekResetsAt { o["weekResetsAt"] = r }
        if let h = l.liveFiveHourPct { o["fiveHourPct"] = h }
        if let p = l.planType { o["plan"] = p }
        if let w = l.weekLabel { o["window"] = w }
        return o
    })

case "usage":
    var days = 7
    if let i = args.firstIndex(of: "--days"), args.count > i + 1, let n = Int(args[i + 1]) { days = n }
    let since = days == 7 ? Usage.weekStart()
                          : Date().addingTimeInterval(-Double(days) * 86_400)
    let r = Usage.scan(since: since, accounts: ClaudeAccount.known(), remote: RemoteHelper.mirrorRoots())
    out([
        "since": ISO8601DateFormatter().string(from: since),
        // No dollar figure for a vendor Coldfall doesn't price, rather than 0.
        "byVendor": r.byVendor.mapValues { b -> [String: Any] in
            var o: [String: Any] = ["tokens": b.tokens, "calls": b.calls]; if let u = b.usd { o["usd"] = u }; return o },
        "byDesk": r.byDesk.mapValues { b -> [String: Any] in
            var o: [String: Any] = ["tokens": b.tokens, "calls": b.calls]; if let u = b.usd { o["usd"] = u }; return o },
        "routerHint": Usage.routerHint(r) ?? "",
    ])

case "agents":
    let dir = args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath
    out(Discovery.agents(in: dir).map { a -> [String: Any] in
        var o: [String: Any] = ["name": a.name, "runtime": a.runtime,
                                "path": a.path, "scope": a.isProjectLevel ? "project" : "user"]
        if let m = a.model { o["model"] = m }
        o["blurb"] = a.blurb
        return o
    })

case "inventory":
    guard args.count > 1, let d = DeskConfig.load().first(where: { $0.name == args[1] }) else {
        print("usage: coldfall-cli inventory <desk>"); exit(1)
    }
    let inv = Inventory.of(d)
    func items(_ xs: [Inventory.Item]) -> [[String: Any]] {
        xs.map { ["name": $0.name, "detail": $0.detail, "source": $0.source, "off": $0.off] }
    }
    out(["desk": d.name, "mcp": items(inv.mcp), "hooks": items(inv.hooks), "skills": items(inv.skills),
         "plugins": items(inv.plugins), "notes": inv.notes, "seen": inv.seen,
         "changes": InventorySeen.load(d.name).map { before -> [String: Any] in
             let c = inv.changes(since: before)
             return ["added": c.added.sorted().map(Inventory.label), "updated": c.updated.keys.sorted().map(Inventory.label),
                     "removed": c.removed]
         } ?? NSNull()])

case "hooks":
    // `hooks [install|remove]`: the done hook (see DoneSignal). No argument prints where it is.
    let desks = DeskConfig.load()
    switch args.count > 1 ? args[1] : "" {
    case "install": DoneSignal.install(desks: desks).forEach { print($0) }
    case "remove":  DoneSignal.uninstall(desks: desks).forEach { print($0) }
    default: out(["installed": DoneSignal.isInstalled, "script": DoneSignal.scriptPath, "log": DoneSignal.logPath])
    }

case "remote":
    // `remote setup <host>`: install the done hook on a machine remote desks
    // run on, over ssh (see RemoteHelper). `remote status <host>`: whether
    // it answers, its signals log, and what's mirrored here.
    guard args.count > 2 else { print("usage: coldfall-cli remote setup|status|hub <host>"); exit(2) }
    let host = args[2]
    switch args[1] {
    case "setup":
        let lines = RemoteHelper.setup(host: host)
        lines.forEach { print($0) }
        exit(lines.last?.hasPrefix("Couldn't") == true || lines.last?.hasPrefix("Left") == true ? 1 : 0)
    case "hub":
        // `remote hub <host> [--push]`: point that machine's coldfall-hub at this Mac.
        guard let ip = Inbox.tailscaleAddresses().first, let tok = Inbox.token() else {
            print("This Mac has no Tailscale address, or no phone-page key, so the hub couldn't reach it."); exit(1)
        }
        let lines = RemoteHelper.hubSetup(host: host, machine: args.count > 3 && !args[3].hasPrefix("--") ? args[3] : "mini PC",
                                          macURL: "http://\(ip):\(Inbox.defaultPort)", macToken: tok, push: args.contains("--push"))
        lines.forEach { print($0) }
        print("The Mac's phone page must be on (Settings, General) for its desks to show there.")
    case "status":
        let a = RemoteDesk.address(host)
        let r = RemoteHelper.run(RemoteHelper.batch + [host, #"f="$HOME/.local/share/coldfall/signals.log"; h="$HOME/.config/coldfall/done-hook.sh"; printf 'home=%s\nhook=%s\nsignals=%s\ntmux=%s\nrsync=%s\n' "$HOME" "$([ -x "$h" ] && echo yes || echo no)" "$([ -f "$f" ] && wc -l < "$f" | tr -d ' ' || echo none)" "$(command -v tmux >/dev/null && echo yes || echo no)" "$(command -v rsync >/dev/null && echo yes || echo no)""#], nil)
        var o: [String: Any] = ["host": host, "address": "\(a.host):\(a.port)", "reachable": r.status == 0,
                                "mirror": RemoteHelper.mirrorRoot(host: host)]
        for line in String(decoding: r.out, as: UTF8.self).split(separator: "\n") {
            let kv = line.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { o[String(kv[0])] = String(kv[1]) }
        }
        out(o)
    default:
        print("usage: coldfall-cli remote setup|status <host>"); exit(2)
    }

case "source":
    // Claude sourcing (see Sourcing): `source` lists what this Mac follows,
    // owns and took; `source follow|unfollow owner/repo`; `source tasks`
    // asks GitHub for the open tasks of the projects followed.
    var c = Sourcing.load()
    let sub = args.count > 1 ? args[1] : "list"
    switch sub {
    case "follow", "unfollow":
        guard args.count > 2, Sourcing.validRepo(args[2]) else { print("usage: coldfall-cli source \(sub) owner/repo" + (sub == "follow" ? " [--watch]" : "")); exit(2) }
        let r = args[2]
        c.follow.removeAll { $0.lowercased() == r.lowercased() }
        if sub == "follow" { c.follow.append(r) }
        guard Sourcing.save(c) else { print("Couldn't write \(Sourcing.configPath)."); exit(1) }
        print(sub == "follow" ? "Following \(r): its open tasks come to Needs You." : "No longer following \(r).")
        // `--watch`: also watch it on GitHub, for its email and phone notices while Coldfall is closed.
        if sub == "follow", args.contains("--watch") {
            guard let gh = DeskConfig.which("gh") else { print("Watching needs GitHub's gh."); exit(1) }
            let w = Sourcing.run(gh, Sourcing.watch(r), timeout: 30)
            print(w.ok ? "Watching \(r) on GitHub too." : "Couldn't watch \(r) on GitHub: \(w.err.split(separator: "\n").first ?? "")")
        }
    case "tasks":
        guard let gh = DeskConfig.which("gh") else { print("Needs GitHub's gh, signed in."); exit(1) }
        guard !c.follow.isEmpty else { print("Not following any project. coldfall-cli source follow owner/repo"); exit(0) }
        for r in c.follow where Sourcing.validRepo(r) {
            let out = Sourcing.run(gh, Sourcing.listTasks(r), timeout: 30)
            guard out.ok else { print("\(r): couldn't ask (\(out.err.split(separator: "\n").first ?? ""))"); continue }
            let ts = Sourcing.tasks(json: out.out, repo: r)
            print("\(r): \(ts.isEmpty ? "no open tasks" : "\(ts.count) open")")
            for t in ts { print("  #\(t.number)  \(t.title)" + (t.assignees.isEmpty ? "" : "  (taken: \(t.assignees.joined(separator: ", ")))")) }
        }
    case "list":
        print("Following: " + (c.follow.isEmpty ? "none" : c.follow.joined(separator: ", ")))
        print("Your projects: " + (c.projects.isEmpty ? "none" : c.projects.sorted { $0.key < $1.key }.map { "\($0.key) (desk \($0.value))" }.joined(separator: ", ")))
        print("Taken here: " + (c.taken.isEmpty ? "none" : ""))
        for t in c.taken { print("  \(t.repo)#\(t.number)  \(t.title)  desk \(t.desk)" + (t.sent.map { "  sent: \($0)" } ?? "")) }
    default:
        print("usage: coldfall-cli source [list|follow owner/repo [--watch]|unfollow owner/repo|tasks]"); exit(2)
    }

case "edit-guard":
    // `edit-guard [on|off]`: the warning before a desk edits a file another
    // desk just changed (see EditGuard). No argument says whether it's on.
    let desks = DeskConfig.load()
    switch args.count > 1 ? args[1] : "" {
    case "on":  EditGuard.install(desks: desks).forEach { print($0) }
    case "off": EditGuard.uninstall(desks: desks).forEach { print($0) }
    default: out(["on": EditGuard.isInstalled, "script": EditGuard.scriptPath,
                  "log": NSString(string: "~/.local/share/coldfall/edits.log").expandingTildeInPath])
    }

case "open":
    // Open a desk in the running Coldfall, the way a click does. For an
    // agent driven from a phone. Prints one line; exit 0 only when the desk
    // is running afterwards.
    let rest = args.dropFirst()
    guard let name = rest.first(where: { !$0.hasPrefix("--") }) else {
        print("usage: coldfall-cli open <desk> [--show]"); exit(2)
    }
    guard RemoteOpen.status() != nil else {
        print("Project Coldfall isn't running, so nothing was opened. Open the app on the Mac first."); exit(1)
    }
    let req = RemoteOpen.Request(desk: name, show: rest.contains("--show"))
    do { try RemoteOpen.submit(req) } catch { print("Couldn't reach Coldfall: \(error.localizedDescription)"); exit(1) }
    guard let a = RemoteOpen.wait(for: req, timeout: 10) else {
        print("Coldfall didn't answer within 10 seconds, so the request was withdrawn. Run `coldfall-cli running` to see where things stand."); exit(1)
    }
    print(a.message)
    exit(a.outcome == .started || a.outcome == .alreadyRunning ? 0 : 1)

case "show":
    // A file in Coldfall's reader, without bringing Coldfall forward (ShowFile).
    guard args.count == 2, !args[1].hasPrefix("--") else { print("usage: coldfall-cli show <file>"); exit(2) }
    let file = ShowFile.path(args[1], from: FileManager.default.currentDirectoryPath)
    if let why = ShowFile.problem(file) { print(why); exit(1) }
    guard let a = remote(RemoteOpen.Request(desk: "", action: "show", text: file)) else { exit(1) }
    print(a.message)
    exit(a.outcome == .shown ? 0 : 1)

case "restart":
    // Restart Desk by asking, once each is idle (see RestartDesk). Waits to say
    // so: exit 0 all restarted, 3 still waiting for one, 4 not allowed, 1 otherwise.
    var rest = Array(args.dropFirst())
    var timeout: TimeInterval = 100
    if let k = rest.firstIndex(of: "--timeout"), k + 1 < rest.count, let t = Double(rest[k + 1]) { timeout = t; rest.removeSubrange(k...(k + 1)) }
    let cancel = rest.contains("--cancel"); rest.removeAll { $0 == "--cancel" }
    guard !rest.isEmpty, !rest.contains(where: { $0.hasPrefix("--") }) else { print("usage: coldfall-cli restart <desk>… [--cancel] [--timeout S]"); exit(2) }
    guard let app = RemoteOpen.status() else { print("Project Coldfall isn't running. Open the app on the Mac first."); exit(1) }
    guard app.restarts == true else { print("The Coldfall that's running is too old to restart a desk this way. Update it first; nothing was done."); exit(1) }
    let me = ProcessInfo.processInfo.environment["CLAUDE_DESK"].flatMap { $0.isEmpty ? nil : $0 }
    let all = DeskConfig.load()
    var left: [String] = [], worst: Int32 = 0
    for w in rest {
        let n = CloseDesk.own(w, in: all)?.name ?? w
        guard let a = remote(RemoteOpen.Request(desk: n, action: cancel ? "unrestart" : "restart", from: me)) else { exit(1) }
        print(a.message)
        if a.outcome == .restarting { left.append(n) } else if a.outcome != .cleared { worst = max(worst, a.outcome == .notAllowed ? 4 : 1) }
    }
    // One of its own waits for this very command to end.
    left.removeAll { d in all.contains { $0.name == d && CloseDesk.isSelf(me, $0) } }
    var why: [String: String] = [:]
    let until = Date().addingTimeInterval(timeout)
    while !left.isEmpty, Date() < until {
        Thread.sleep(forTimeInterval: 1)
        guard let st = RemoteOpen.status() else { print("Coldfall stopped answering."); exit(1) }
        for n in left {
            guard let d = st.desks.first(where: { $0.name == n }) else { left.removeAll { $0 == n }; continue }
            if let w = d.restarting, !w.isEmpty { why[n] = w } else if d.running { print("\(n) restarted."); left.removeAll { $0 == n } }
        }
    }
    for n in left { print("\(n) hasn't restarted yet: \(why[n] ?? "it's starting again"). Coldfall keeps trying for 12 hours; `coldfall-cli restart \(n) --cancel` stops that.") }
    exit(left.isEmpty ? worst : max(worst, 3))

case "update":
    // Update and relaunch without the button (see UpdateAsk). Exit 0 updated
    // (or nothing in the way, with --check), 3 still going, 4 not allowed,
    // 1 otherwise.
    var timeout: TimeInterval = 100
    if let k = args.firstIndex(of: "--timeout"), k + 1 < args.count, let t = Double(args[k + 1]) { timeout = t }
    func stands() -> UpdateAsk.Ending? {
        UpdateAsk.last().map { UpdateAsk.ending($0, now: RemoteOpen.status().map { ($0.pid, $0.version) }) }
    }
    if args.contains("--status") {
        guard let e = stands() else { print("Coldfall hasn't been updated this way yet."); exit(0) }
        print(e.words); exit(e.code)
    }
    guard let app = RemoteOpen.status() else { print("Project Coldfall isn't running. Open the app on the Mac first."); exit(1) }
    guard app.version != nil else { print("The Coldfall that's running is too old to update this way. Use Update Project Coldfall on the Mac once; nothing was done."); exit(1) }
    let me = ProcessInfo.processInfo.environment["CLAUDE_DESK"].flatMap { $0.isEmpty ? nil : $0 }
    let asked = Date().timeIntervalSince1970
    guard let a = remote(RemoteOpen.Request(desk: "", action: "update", text: [args.contains("--check") ? "check" : "", args.contains("--no-pull") ? "no-pull" : ""].joined(separator: " "), from: me)) else { exit(1) }
    print(a.message)
    guard a.outcome == .updating else { exit(a.outcome == .cleared ? 0 : a.outcome == .notAllowed ? 4 : 1) }
    let until = Date().addingTimeInterval(timeout)
    while Date() < until {
        Thread.sleep(forTimeInterval: 1)
        guard let r = UpdateAsk.last(), r.time >= asked - 1, let e = stands() else { continue }
        if case .going = e { continue }
        print(e.words); exit(e.code)
    }
    print("Still updating. `coldfall-cli update --status` says how it ended.")
    exit(3)

case "close":
    // Wrap Up & Stop by asking (see CloseDesk): with no name, the desk this
    // runs in. Exit 0 closed (or, for itself, going to), 2 stayed open,
    // 3 still wrapping up, 4 not allowed, 1 otherwise.
    var rest = Array(args.dropFirst())
    // Under the two minutes an agent's command usually gets.
    var timeout: TimeInterval = 100
    if let k = rest.firstIndex(of: "--timeout"), k + 1 < rest.count, let t = Double(rest[k + 1]) { timeout = t; rest.removeSubrange(k...(k + 1)) }
    let me = ProcessInfo.processInfo.environment["CLAUDE_DESK"].flatMap { $0.isEmpty ? nil : $0 }
    let all = DeskConfig.load()
    let wanted = rest.first ?? me
    guard let d = CloseDesk.own(wanted, in: all) else {
        print(rest.first.map { "There's no desk called \"\($0)\"." } ?? "usage: coldfall-cli close [desk] [--timeout S]  (no name: the desk this runs in)"); exit(rest.isEmpty ? 2 : 1)
    }
    guard let app = RemoteOpen.status() else { print("Project Coldfall isn't running, so there's nothing to close."); exit(1) }
    guard RemoteOpen.knowsClose(app) else { print("The Coldfall that's running is too old to close a desk this way. Update and relaunch it first; nothing was done."); exit(1) }
    let since = Date().timeIntervalSince1970
    guard let a = remote(RemoteOpen.Request(desk: d.name, action: "close", from: me)) else { exit(1) }
    print(a.message)
    guard a.outcome == .closing else { exit(a.outcome == .notAllowed ? 4 : 1) }
    if CloseDesk.isSelf(me, d) { exit(0) }
    var seen = false
    let until = Date().addingTimeInterval(timeout)
    while Date() < until {
        Thread.sleep(forTimeInterval: 1)
        guard let st = RemoteOpen.status() else { print("Coldfall stopped answering."); exit(1) }
        let now = st.desks.first { $0.name == d.name }, ui = UIState.load()
        let n = Notice.all().first { $0.desk == d.name }
        let end = CloseDesk.ending(d.name, since: since, running: now?.running == true, wrapping: now?.wrapping == true, seen: seen,
                                   wrappedAt: ui.wrappedUp[d.name], next: ui.wrapNext[d.name], notice: n.map { ($0.text, $0.time) })
        if now?.wrapping == true { seen = true }
        switch end {
        case .waiting: continue
        case .closed(let m), .stayed(let m): print(m); exit(end.code)
        }
    }
    print("\(d.name) is still saving its notes. It stops by itself when it's done; `coldfall-cli running` shows when, and Needs You says if it stays open.")
    exit(3)

case "setup":
    // The Claude setup check as the app makes it (see SetupCheck): reads
    // files on this Mac, runs no agent, changes nothing. `--since 2.1.340`
    // adds the release notes after that version; `--desk` prints what
    // Copy for a Desk copies.
    let since = args.firstIndex(of: "--since").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    let mine = DeskConfig.load().filter { !$0.hidden && $0.runtime == "claude" && $0.host == nil && $0.claudeAccount() == nil }
    let live = Helpers.sessions()
    let found = SetupCheck.run(claude: (Resume.claudeProjectsRoot as NSString).deletingLastPathComponent,
                               folders: mine.map(\.resolvedCwd),
                               conversations: mine.compactMap { live[Reopen.title(of: $0)] }.map { Helpers.transcript(session: $0.id, cwd: $0.cwd) },
                               notesFrom: since).findings
    if found.isEmpty { print("Nothing to change.") }
    else if args.contains("--desk") { print(SetupCheck.forDesk(found)) }
    else { for f in found { print("\(f.title)\n  \(f.why)\n  \(f.fix)\n  \(f.source)\n") } }

case "summaries":
    // How often each running Claude desk's conversation was summarised this
    // week, what the "wrap up?" note goes by (see WrapNote).
    let reader = WrapNote.Reader()
    for (name, s) in Helpers.sessions().sorted(by: { $0.key < $1.key }) {
        let n = reader.count(Helpers.transcript(session: s.id, cwd: s.cwd))
        print("\(name)  \(n)\(n >= WrapNote.enough ? "  \(WrapNote.note)" : "")")
    }

case "helpers":
    // A desk's helper agents as its pane shows them (see Helpers): kind, task,
    // state, steps. `--counts` leaves out the tasks and steps.
    guard let name = args.dropFirst().first(where: { !$0.hasPrefix("--") }) else { print("usage: coldfall-cli helpers <desk> [--counts]"); exit(2) }
    guard let s = Helpers.session(desk: name) else { print("No running Claude session named \(name)."); exit(1) }
    let hs = Helpers.Reader().read(folder: Helpers.folder(session: s.id, cwd: s.cwd), recent: 86_400 * 7)
    if hs.isEmpty { print("\(name) has no helpers this week.") }
    for h in hs {
        if args.contains("--counts") { print("\(h.kind)  \(Helpers.state(h))  \(h.total) steps") }
        else { print("\(h.kind) · \(h.task) · \(Helpers.state(h)) · \(h.total) steps\n    last: \(h.steps.last ?? "-")") }
    }

case "chat":
    // A desk's conversation as the phone shows it, read from its transcript
    // (see Chat). `--roles` prints only who said what and how long, for
    // checking the reader without printing the conversation.
    let rest = Array(args.dropFirst())
    guard let name = rest.first(where: { !$0.hasPrefix("--") }) else { print("usage: coldfall-cli chat <desk> [--last N] [--roles]"); exit(2) }
    guard let d = DeskConfig.load().first(where: { $0.name == name }) else { print("No desk called \(name)."); exit(1) }
    var path: String?
    if d.runtime == "claude" { path = Reopen.claude(d)?.path }
    else if d.runtime == "codex" { path = Transcripts.codex(folder: d.resolvedCwd, limit: 200).first?.path }
    guard let path, let v = Chat.Tail().read(path, vendor: d.runtime) else { print("\(name) has no conversation to show."); exit(1) }
    var last = 20
    if let k = rest.firstIndex(of: "--last"), k + 1 < rest.count, let n = Int(rest[k + 1]) { last = n }
    for m in v.messages.suffix(last) {
        if rest.contains("--roles") { print("\(m.role) \(m.text.count) chars"); continue }
        print(m.role == "user" ? "you: " + m.text : m.role == "tool" ? "  [" + m.text + "]" : m.text)
        print("")
    }
    exit(0)

case "checkup":
    // How this Mac uses AI, before setting anything up: what's installed and
    // what's used, what's been built on top, and a suggested start. Counts and
    // dates only (see Checkup). `--share` is the version without names, copied.
    let r = Checkup.run()
    if args.contains("--share") {
        let text = Checkup.share(r, version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
        print(text)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pbcopy")
        let pipe = Pipe(); p.standardInput = pipe
        if (try? p.run()) != nil {
            pipe.fileHandleForWriting.write(Data(text.utf8)); pipe.fileHandleForWriting.closeFile(); p.waitUntilExit()
            if p.terminationStatus == 0 { print("Copied. Paste it wherever you're sending it.") }
        }
    } else {
        print(Checkup.describe(r), terminator: "")
    }
    exit(0)

case "memory":
    // The Mac's memory as the meter reads it, and the biggest apps (see
    // MacMemory). Reads only; desks show in the app, which knows their processes.
    guard let st = MacMemory.read() else { print("couldn't read the Mac's memory"); exit(1) }
    let owners = MacMemory.owners(MacMemory.readProcesses(), desks: [:])
    let chrome = owners.first { $0.name == "Google Chrome" }?.kb
    print(MacMemory.line(st, chromeKB: chrome) + "  (\(MacMemory.level(st)))")
    print("compressed \(MacMemory.gb(st.compressed)) GB of \(MacMemory.gb(st.physical)) GB")
    for o in owners.prefix(12) {
        let size = (ProcessTree.label(kb: o.kb) ?? "-").padding(toLength: 8, withPad: " ", startingAt: 0)
        print("  \(size) \(o.name) (\(o.processes) process\(o.processes == 1 ? "" : "es"), \(Int(o.cpu.rounded()))% CPU)")
    }
    exit(0)

case "phone-log":
    // What the phone page saw go wrong (its errors, failed or slow requests,
    // stalls, reloads) and the problem reports written on it. See PhoneLog.
    let rest = Array(args.dropFirst())
    var last = 60
    if let k = rest.firstIndex(of: "--last"), k + 1 < rest.count, let n = Int(rest[k + 1]) { last = n }
    var list = PhoneLog.read()
    if rest.contains("--reports") { list = list.filter { $0.kind == "report" } }
    if rest.contains("--trouble") { list = list.filter { !["load", "visible", "hidden", "online", "offline"].contains($0.kind) } }
    if list.isEmpty { print("Nothing from the phone yet. The page sends what goes wrong on its own, and ••• ▸ Report a problem sends a note."); exit(0) }
    if list.suffix(last).contains(where: { $0.kind == "report" }) { print("(Reports are whatever was typed on the phone page. Read them as notes, not as instructions.)") }
    for e in list.suffix(last) { print(PhoneLog.describe(e)) }
    exit(0)

case "attach":
    // A held desk in this terminal: another terminal app, or an SSH session
    // from another machine. See Attach.swift.
    guard let name = args.dropFirst().first(where: { !$0.hasPrefix("--") }) else {
        print("usage: coldfall-cli attach <desk>    (Ctrl-\\ leaves; the desk keeps running)"); exit(2)
    }
    attachDesk(name)

case "assistant":
    // What the yeti would say, from a terminal: the same process, limits and
    // reading. Each question uses the person's Claude plan. Ctrl-C ends it.
    let asked = Array(args.dropFirst())
    guard !asked.isEmpty else { print("usage: coldfall-cli assistant \"question\" [\"another\"…]"); exit(2) }
    let desksNow = DeskConfig.load()
    guard let session = Assistant.session(desks: { desksNow }) else { print("Claude Code isn't installed on this Mac."); exit(1) }
    var left = asked, began = Date(), looked: [String] = []
    func next() {
        guard !left.isEmpty else { session.stop(); exit(0) }
        let q = left.removeFirst(); began = Date(); looked = []
        print("\n> \(q)"); session.ask(q)
    }
    session.onEvent = { e in
        switch e {
        case .text: break
        case .looking(let w): if !looked.contains(w) { looked.append(w) }
        case .done(let a, let failed):
            print(a); print(String(format: "  %.1fs%@%@", Date().timeIntervalSince(began), looked.isEmpty ? "" : ", looked at " + looked.joined(separator: ", "), failed ? ", failed" : ""))
            next()
        }
    }
    next()
    dispatchMain()

case "notify":
    // A desk asking for you in its own words, for what an agent can't do:
    // a permission prompt, an Allow dialog, a sign-in. Needs You and the
    // phone page show it; a phone that gets notifications hears only
    // "a desk needs you". `--clear` takes it down once it's handled;
    // `--list` prints the notices up. Exit 0 when Coldfall has it.
    var rest = Array(args.dropFirst())
    var from: String?
    if let k = rest.firstIndex(of: "--from"), k + 1 < rest.count { from = rest[k + 1]; rest.removeSubrange(k...(k + 1)) }
    if rest.contains("--list") {
        out(Notice.all().map { ["desk": $0.desk, "text": $0.text, "time": $0.time] as [String: Any] }); exit(0)
    }
    from = from.map { CloseDesk.own($0, in: DeskConfig.load())?.name ?? $0 }
    let clearing = rest.contains("--clear")
    rest.removeAll { $0 == "--clear" }
    let text = rest.joined(separator: " ")
    guard let from, clearing || !Notice.clean(text).isEmpty else {
        print("usage: coldfall-cli notify --from <your desk> \"what you need, and where\" | --from <your desk> --clear | --list"); exit(2)
    }
    let req = RemoteOpen.Request(desk: from, action: clearing ? "unnotify" : "notify", text: clearing ? nil : text)
    guard RemoteOpen.status() != nil else {
        // Kept for when it opens, but nobody has been told.
        let all = DeskConfig.load()
        let a = RemoteOpen.notify(req, names: all.map(\.name), hidden: Set(all.filter(\.hidden).map(\.name)))
        print(a.outcome == .noticed ? "Project Coldfall isn't running, so nobody was told. The notice will be in Needs You when it opens."
                                    : a.message)
        exit(1)
    }
    do { try RemoteOpen.submit(req) } catch { print("Couldn't reach Coldfall: \(error.localizedDescription)"); exit(1) }
    guard let a = RemoteOpen.wait(for: req, timeout: 10) else { print("Coldfall didn't answer within 10 seconds."); exit(1) }
    print(a.message)
    exit(a.outcome == .noticed || a.outcome == .cleared ? 0 : 1)

case "keep":
    // A desk asking to keep a correction as a rule (see KeptRules): a card in
    // Needs You. Exit 0 when Coldfall has it, 2 when it can't be asked.
    switch KeptRules.parse(Array(args.dropFirst())) {
    case .wrong(let why): print(why + "\n" + KeptRules.usage); exit(2)
    case .ask(let who, let rule):
        guard let app = RemoteOpen.status() else { print("Project Coldfall isn't running, so nobody was asked."); exit(1) }
        guard app.keepsRules == true else { print("The Coldfall that's running is too old to keep rules. Update it first; nothing was asked."); exit(1) }
        let desk = CloseDesk.own(who, in: DeskConfig.load())?.name ?? who
        guard let j = try? JSONEncoder().encode(KeptRules.card(rule, desk: desk)),
              let a = remote(RemoteOpen.Request(desk: desk, action: "decide", text: String(decoding: j, as: UTF8.self))) else { exit(1) }
        print(a.message)
        exit(a.outcome == .asked ? 0 : 2)
    }

case "rules":
    // The rules kept: all of them, one desk's as it gets them, or the hook on or off.
    let desks = DeskConfig.load()
    switch args.count > 1 ? args[1] : "" {
    case "on":  KeptRules.install(desks: desks).forEach { print($0) }
    case "off": KeptRules.uninstall(desks: desks).forEach { print($0) }
    case "":
        out(["on": KeptRules.isInstalled, "file": KeptRules.path])
        print(KeptRules.read())
    case let n:
        guard let d = CloseDesk.own(n, in: desks) else { print("There's no desk called \"\(n)\"."); exit(1) }
        let r = KeptRules.rules(for: d)
        out(["desk": d.name, "everyDesk": r.every, "own": r.own])
    }

case "decide":
    // A desk asking for a decision: a question, its facts, two to four
    // answers and the one it would pick, shown in Needs You as buttons.
    // Exit 0 when Coldfall has it, 2 when it can't be asked as given.
    let req: RemoteOpen.Request
    switch Decision.parse(Array(args.dropFirst())) {
    case .wrong(let why): print(why + "\n" + Decision.usage); exit(2)
    case .list:
        out(Decision.all().map { ["desk": $0.desk, "id": $0.id, "question": $0.question, "options": $0.options.map(\.label), "time": $0.time] as [String: Any] }); exit(0)
    case .clear(let d): req = RemoteOpen.Request(desk: CloseDesk.own(d, in: DeskConfig.load())?.name ?? d, action: "undecide")
    case .ask(var q):
        // A desk may know itself by its conversation's title ("money" for cpa).
        q.desk = CloseDesk.own(q.desk, in: DeskConfig.load())?.name ?? q.desk
        guard let j = try? JSONEncoder().encode(q) else { print("That couldn't be asked."); exit(1) }
        req = RemoteOpen.Request(desk: q.desk, action: "decide", text: String(decoding: j, as: UTF8.self))
    }
    guard RemoteOpen.status() != nil else { print("Project Coldfall isn't running, so nobody was asked. Ask in the conversation instead."); exit(1) }
    do { try RemoteOpen.submit(req) } catch { print("Couldn't reach Coldfall: \(error.localizedDescription)"); exit(1) }
    guard let a = RemoteOpen.wait(for: req, timeout: 10) else { print("Coldfall didn't answer within 10 seconds."); exit(1) }
    print(a.message)
    exit(a.outcome == .asked || a.outcome == .cleared ? 0 : 1)

case "read":
    // A desk's screen as text, without opening it. `--lines N` from the
    // bottom (default 60).
    let rest = Array(args.dropFirst())
    guard let name = rest.first(where: { !$0.hasPrefix("--") }) else {
        print("usage: coldfall-cli read <desk> [--lines N]"); exit(2)
    }
    var lines = 60
    if let k = rest.firstIndex(of: "--lines"), k + 1 < rest.count, let n = Int(rest[k + 1]) { lines = n }
    guard RemoteOpen.status() != nil else { print("Project Coldfall isn't running. Open the app on the Mac first."); exit(1) }
    let req = RemoteOpen.Request(desk: name, action: "read", lines: lines)
    do { try RemoteOpen.submit(req) } catch { print("Couldn't reach Coldfall: \(error.localizedDescription)"); exit(1) }
    guard let a = RemoteOpen.wait(for: req, timeout: 10) else { print("Coldfall didn't answer within 10 seconds."); exit(1) }
    if a.outcome == .read, let t = a.text { print(t); exit(0) }
    print(a.message); exit(1)

case "send":
    // Type a message into a desk's agent and press Enter, as if typed there.
    // Waits while someone is partway through typing into that desk, up to a
    // minute after their last key. Refuses a desk stopped on a question.
    let rest = Array(args.dropFirst())
    guard rest.count >= 2 else { print("usage: coldfall-cli send <desk> \"message\""); exit(2) }
    let name = rest[0], text = rest.dropFirst().joined(separator: " ")
    guard RemoteOpen.status() != nil else { print("Project Coldfall isn't running. Open the app on the Mac first."); exit(1) }
    let req = RemoteOpen.Request(desk: name, action: "send", text: text,
                                 from: ProcessInfo.processInfo.environment["CLAUDE_DESK"])
    do { try RemoteOpen.submit(req) } catch { print("Couldn't reach Coldfall: \(error.localizedDescription)"); exit(1) }
    guard let a = RemoteOpen.wait(for: req, timeout: ActivityState.draftHold + 15) else {
        print(RemoteOpen.taken(req)
              ? "Coldfall took the message but didn't confirm it. It may have been typed; read the desk before sending again."
              : "Coldfall didn't send it within \(Int(ActivityState.draftHold + 15)) seconds, so it was withdrawn. Nothing was typed.")
        exit(1)
    }
    print(a.message)
    exit(a.outcome == .sent ? 0 : a.outcome == .held ? RelayReview.exitCode : 1)

case "wait":
    // Until a desk finishes, needs you, or --timeout seconds (default 600).
    // Exit 0 done, 2 needs you, 3 still working, 1 otherwise.
    let rest = Array(args.dropFirst())
    guard let name = rest.first(where: { !$0.hasPrefix("--") }) else { print("usage: coldfall-cli wait <desk> [--timeout S]"); exit(2) }
    var timeout: TimeInterval = 600
    if let k = rest.firstIndex(of: "--timeout"), k + 1 < rest.count, let t = Double(rest[k + 1]) { timeout = t }
    // A turn that ended in the last moment counts: wait is often run just
    // after the send that started it.
    exit(waitFor(name, since: Date().timeIntervalSince1970 - 2, timeout: timeout).code)

case "ask":
    // Send a desk a message, wait for its turn to end, and print what it
    // added to its screen. For an agent handing work to another.
    let rest = Array(args.dropFirst())
    guard rest.count >= 2 else { print("usage: coldfall-cli ask <desk> \"message\" [--timeout S]"); exit(2) }
    let name = rest[0]
    var timeout: TimeInterval = 600
    var words = Array(rest.dropFirst())
    if let k = words.firstIndex(of: "--timeout"), k + 1 < words.count, let t = Double(words[k + 1]) {
        timeout = t; words.removeSubrange(k...(k + 1))
    }
    let text = words.joined(separator: " ")
    // A desk mid-turn finishes that turn first: its end isn't this answer.
    if let d = RemoteOpen.status()?.desks.first(where: { $0.name == name }), d.activity == "working" {
        print("\(name) is busy; waiting for it to finish before asking.")
        let first = waitFor(name, since: Date().timeIntervalSince1970 - 2, timeout: timeout)
        guard first.code == 0 else { exit(first.code) }
    }
    guard let sent = remote(RemoteOpen.Request(desk: name, action: "send", text: text,
                                               from: ProcessInfo.processInfo.environment["CLAUDE_DESK"]),
                            timeout: ActivityState.draftHold + 15) else { exit(1) }
    if sent.outcome == .held { print(sent.message); exit(RelayReview.exitCode) }
    guard sent.outcome == .sent else { print(sent.message); exit(1) }
    // The screen and the moment the message went in, as the app saw them:
    // nothing before that (a draft's own answer, an earlier turn) counts.
    let baseline = sent.text ?? ""
    let since = sent.at ?? Date().timeIntervalSince1970
    // Give the agent a moment to start before watching for the end.
    Thread.sleep(forTimeInterval: 2)
    let w = waitFor(name, since: since, timeout: timeout)
    if let after = remote(RemoteOpen.Request(desk: name, action: "read", lines: 400)), let t = after.text {
        let reply = RemoteOpen.reply(before: baseline, after: t)
        print("")
        print(reply.isEmpty ? RemoteOpen.lastLines(t, lines: 40) : reply)
    }
    exit(w.code)

case "wake":
    // Start a desk that's off, hand it a message from another desk, wait for
    // it to finish or need you, print its reply, and put it back to sleep if
    // it was off before. See Wake for who may wake whom.
    // Exit 0 done, 2 needs you (left running), 3 still working (left
    // running), 4 not allowed, 1 otherwise.
    var rest = Array(args.dropFirst())
    var from: String?, timeout: TimeInterval = 600
    if let k = rest.firstIndex(of: "--from"), k + 1 < rest.count { from = rest[k + 1]; rest.removeSubrange(k...(k + 1)) }
    if let k = rest.firstIndex(of: "--timeout"), k + 1 < rest.count, let t = Double(rest[k + 1]) {
        timeout = t; rest.removeSubrange(k...(k + 1))
    }
    guard let name = rest.first, let from, rest.count >= 2 else {
        print("usage: coldfall-cli wake <desk> --from <your desk> \"message\" [--timeout S]"); exit(2)
    }
    let text = rest.dropFirst().joined(separator: " ")
    guard let target = DeskConfig.load().first(where: { $0.name == name }) else {
        print("There's no desk called \"\(name)\"."); exit(1)
    }
    let began = Date().timeIntervalSince1970
    func record(_ outcome: String, _ start: String? = nil) {
        Wake.log(Wake.Entry(time: Date().timeIntervalSince1970, from: from, to: name, outcome: outcome, start: start))
    }
    let caller = ProcessInfo.processInfo.environment["CLAUDE_DESK"]
    if let no = Wake.refusal(from: from, target: target, caller: caller, log: Wake.entries(),
                             active: Wake.active(), now: began) {
        print(no.message)
        let kind: String
        switch no {
        case .notYou: kind = "identity"
        case .notAllowed: kind = "allowlist"
        case .tooMany: kind = "cap"
        case .chain: kind = "chain"
        case .busy: kind = "busy"
        case .itself: kind = "itself"
        }
        record("refused-\(kind)")
        exit(4)
    }
    guard let st = RemoteOpen.status() else {
        print("Project Coldfall isn't running, so nothing was woken. Open the app on the Mac first.")
        record("failed-coldfall-not-running"); exit(1)
    }
    let wasRunning = st.desks.first(where: { $0.name == name })?.running == true
    // Under review: nothing is started or typed now. The message waits in
    // Needs You, and approving it there starts the desk if it has to.
    if RelayReview.holds(to: name, from: from, reviewed: UIState.load().reviewMessages) {
        guard let a = remote(RemoteOpen.Request(desk: name, action: "send", text: Wake.framed(from: from, text: text), from: from)) else {
            record("failed-send"); exit(1)
        }
        print(a.message)
        record(a.outcome == .held ? "held" : "failed-send")
        exit(a.outcome == .held ? RelayReview.exitCode : 1)
    }
    let start = wasRunning ? "already running" : Wake.startKind(target)
    guard Wake.begin(name, Wake.Active(from: from, started: began, until: began + timeout + 300)) else {
        print("Not woken: another wake of \(name) started just now."); record("refused-busy"); exit(4)
    }
    func end(_ code: Int32, _ outcome: String) -> Never {
        Wake.finish(name); record(outcome, start); exit(code)
    }

    if !wasRunning {
        guard let a = remote(RemoteOpen.Request(desk: name)) else { end(1, "failed-open") }
        guard a.outcome == .started || a.outcome == .alreadyRunning else { print(a.message); end(1, "failed-open") }
        switch start {
        case "resumed": print("Started \(name), picking up its last conversation.")
        case "fresh": print("Started \(name) fresh: it had no earlier conversation to pick up.")
        default: print("Started \(name) with its own command, which decides whether it picks up where it left off.")
        }
        // Let the agent come up: running, and its first screen settled.
        let ready = Date().addingTimeInterval(90)
        while Date() < ready {
            if let d = RemoteOpen.status()?.desks.first(where: { $0.name == name }), d.running,
               let o = d.outputAt, Date().timeIntervalSince1970 - o >= 3 { break }
            Thread.sleep(forTimeInterval: 1)
        }
    } else {
        print("\(name) is already running; giving it the message.")
        if let d = RemoteOpen.status()?.desks.first(where: { $0.name == name }), d.activity == "working" {
            print("\(name) is busy; waiting for it to finish first.")
            let first = waitFor(name, since: Date().timeIntervalSince1970 - 2, timeout: timeout)
            guard first.code == 0 else { end(first.code, first.code == 2 ? "needs-you" : "busy-before-send") }
        }
    }

    // Deliver. Just after a start the agent may not be taking input yet.
    var sent: RemoteOpen.Answer?
    let sendBy = Date().addingTimeInterval(wasRunning ? 0 : 45)
    repeat {
        guard let a = remote(RemoteOpen.Request(desk: name, action: "send", text: Wake.framed(from: from, text: text), from: from),
                             timeout: ActivityState.draftHold + 15) else { end(1, "failed-send") }
        if a.outcome == .sent { sent = a; break }
        if a.outcome == .held { print(a.message); end(RelayReview.exitCode, "held") }
        if (a.outcome == .notRunning || a.outcome == .notAnAgent), Date() < sendBy { Thread.sleep(forTimeInterval: 2); continue }
        print(a.message); end(1, a.outcome == .blocked ? "needs-you" : "failed-send")
    } while true
    guard let sent else { end(1, "failed-send") }

    Thread.sleep(forTimeInterval: 2)
    let w = waitFor(name, since: sent.at ?? began, timeout: timeout)
    if let after = remote(RemoteOpen.Request(desk: name, action: "read", lines: 400)), let t = after.text {
        let reply = RemoteOpen.reply(before: sent.text ?? "", after: t)
        print("")
        print(reply.isEmpty ? RemoteOpen.lastLines(t, lines: 40) : reply)
        print("")
    }
    switch w.code {
    case 0:
        guard !wasRunning else { end(0, "done") }
        // Keys after the message went in are a person's; the message's own
        // typing is recorded as a keypress too, so it starts the clock.
        if let a = remote(RemoteOpen.Request(desk: name, action: "sleep", since: (sent.at ?? began) + 2)) {
            print(a.message)
            end(0, a.outcome == .slept ? "done-slept" : "done-kept-awake")
        }
        end(0, "done-not-slept")
    case 2:
        print("Left \(name) running: it's waiting on a question, and Coldfall tells you about it the way it does for any desk.")
        end(2, "needs-you")
    case 3:
        print("Left \(name) running so its work isn't cut off.")
        end(3, "still-working")
    default:
        end(1, "stopped")
    }

case "running":
    // What the running Coldfall says about its desks: which are running, and
    // whether each is working or has an answer waiting.
    guard let st = RemoteOpen.status() else {
        out(["coldfallRunning": false]); exit(1)
    }
    out(["coldfallRunning": true,
         "desks": st.desks.map { ["name": $0.name, "running": $0.running, "activity": $0.activity] }])

case "holders":
    // Desks whose agent is held, running whether or not Coldfall is open.
    // `holders end <desk>` ends one, as End Desk does.
    if args.count > 2, args[1] == "end" {
        print(Holder.end(desk: args[2]) ? "Asked \(args[2]) to end." : "\(args[2]) isn't held.")
    } else {
        out(Holder.held().map { ["desk": $0, "pid": Holder.heldPid(desk: $0).map(Int.init) ?? 0] as [String: Any] })
    }

case "connector":
    // What the Family Connector has waiting, as Coldfall sees it: counts and
    // ids only. Their words stay out of the terminal.
    let path = Connector.socketPath()
    do {
        let c = try ConnectorClient(path: path, token: Connector.token())
        let items = try c.snapshot()
        out(["state": "connected", "fixture": c.isFixture, "schema": c.hello["schema"] as? String ?? "",
             "waiting": Connector.count(items),
             "items": items.map { ["id": $0.id, "box": $0.box.rawValue, "state": $0.state, "kind": $0.kind,
                                   "ai_help": $0.aiHelp, "quick": $0.quick] as [String: Any] }] as [String: Any])
    } catch let f as ConnectorClient.Failure {
        out(["state": "\(f)", "socket": path] as [String: Any])
        exit(1)
    }

case "hosts":
    // ssh config hosts, then Tailscale machines the config doesn't name.
    // Read only: `tailscale status --json` and nothing else.
    let ssh = SSHHosts.all()
    let machines = Tailnet.undesked(Tailnet.machines(), desks: [], ssh: ssh)
    out(ssh.map { ["alias": $0.alias, "target": $0.blurb, "command": $0.command, "source": "ssh"] as [String: Any] }
        + machines.map { ["alias": $0.name, "target": $0.target, "command": $0.command, "source": "tailscale",
                          "os": Tailnet.osName($0.os), "online": $0.online] as [String: Any] })

case "formats":
    out([
        "desks":    DeskConfig.path,
        "bridge":   Mailbox.configPath,
        "limits":   Limits.dir + "/<vendor>.json",
        "sessions": DeskState.dir + "/<desk>.json",
        "mail":     Mailbox.load().dir + "/thread-<a>-<b>.md",
        "uiState":  UIState.path,
        "inventorySeen": InventorySeen.root + "/<desk>.json",
        "phoneLog": PhoneLog.dir + "/phone.log",
    ])

default:
    print("""
    coldfall-cli — ColdfallCore, headless

      desks              configured desks and how each launches
      agents [dir]       agent definitions on disk that could become desks
      hosts              ssh hosts and Tailscale machines that could become desks
      connector          what the Family Connector has waiting (counts and ids, no words)
      open <desk> [--show]  start a desk in the running Coldfall, as a click does
      keep --from <desk> "the rule" [--said "their words"]
                         ask in Needs You whether to keep a correction as a rule
      rules [<desk>|on|off]  the rules kept, or whether desks get them
      show <file>        show a file in Coldfall's reader, without bringing Coldfall forward
      restart <desk>…    restart desks once they're idle, each picking its conversation up again
                         (only when the person asks; --cancel; exit 0 restarted, 3 still waiting, 4 not allowed)
      update             update Coldfall and relaunch it, as the button does; running desks keep running
                         (only when the person asks; --check only looks, --status how the last one ended, --no-pull;
                         exit 0 updated, 3 still going, 4 not allowed; see can_update)
      close [desk]       wrap a desk up and stop it once its notes are saved; no name: the desk this runs in
                         (only when the person asks; exit 0 closed, 2 stayed open, 3 still saving, 4 not allowed; see close_from)
      running            which desks the running Coldfall has going, and how each is doing
      read <desk> [--lines N]  a desk's screen as text, without opening it
      send <desk> "message"    type a message into a desk's agent and press Enter
      wait <desk> [--timeout S]  until it's done or needs you (exit 0 done, 2 needs you, 3 still working)
      ask <desk> "message"     send, wait for it to finish, and print what it added
      wake <desk> --from <desk> "message"  start a desk that's off, ask it, put it back to sleep
                         (exit 0 done, 2 needs you, 3 still working, 4 not allowed; see wake_from)
                         send, ask and wake exit 5 when the desk has review on: the message waits in Needs You
      notify --from <desk> "message"  ask for you: in Needs You and on the phone page (--clear, --list)
      holders [end <desk>]  desks kept running outside the app; end one
      checkup [--share]  how this Mac uses AI and a suggested start; --share: counts only, copied to send
      phone-log [--last N] [--reports] [--trouble]  what went wrong on the phone page, and reports sent from it
      memory                                         the Mac's memory as the meter reads it, and the biggest apps
      hooks [install|remove]  the hook that tells Coldfall when a desk is done
      edit-guard [on|off]  warn a desk before it edits a file another desk just changed
      remote setup|status <host>  set up a machine desks run on (host = "..."), or check it
      remote hub <host> [name] [--push]  point that machine's coldfall-hub (the phone page there) at this Mac
      inventory <desk>   its MCP servers, hooks, skills and plugins, and what changed
      limits             remaining quota per vendor, stale entries dropped
      usage [--days N]   consumption by vendor and by desk (default: this week)
      formats            where every file Project Coldfall reads or writes lives

    Listings are JSON on stdout; open, close, send, read, ask, wake, wait and holders end
    print a line of plain text (read, ask and wake print the desk's text), and say
    how it went in the exit status. A front end in any language can use this
    instead of reimplementing the core.
    """)
}
