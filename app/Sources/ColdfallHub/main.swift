import Foundation
import ColdfallCore

// coldfall-hub: the phone page, served by an always-on machine (the mini PC).
//
// It serves the same page the Mac's Coldfall does (the core's Inbox), for:
//   - this machine's own desks: the tmux sessions RemoteDesk starts (`cf-<desk>`),
//     read and typed into with TmuxDesks;
//   - the Mac's desks, while the Mac answers: every request about one is passed
//     on to the Mac's own phone page as it is, with a proof only the Mac's key
//     can make (Inbox.hubProof), so the phone's Face ID here counts there.
// The desk list is both, each row tagged with its machine. When the Mac is
// asleep or away, the page still answers for this machine's desks.
//
// Configuration: ~/.config/coldfall/hub.json (owner-only, it holds the Mac's key):
//   { "machine": "mini PC",
//     "mac": { "url": "http://<mac's tailscale address>:47100", "token": "<the Mac's inbox-token>" },
//     "bind": ["<this machine's tailscale address>"],      // optional: else `tailscale ip -4`
//     "names": ["minipc.<tailnet>.ts.net"] }                // optional: other names it's reached by
// The phone page's own key is this machine's ~/.config/coldfall/inbox-token, made on first run.

setvbuf(stdout, nil, _IOLBF, 0)

struct Config {
    var machine = "mini PC"
    var macURL: URL?
    var macToken: String?
    var macLabel = "Mac"
    var bind: [String] = []
    var names: [String] = []
    var port = Int(Inbox.defaultPort)
    /// Notifications to phones that subscribed here (off unless set).
    var push = false

    static func load(_ path: String) -> Config {
        var c = Config()
        guard let d = FileManager.default.contents(atPath: path),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return c }
        Secret.ownerOnly(path)
        if let m = j["machine"] as? String, !m.isEmpty { c.machine = m }
        if let mac = j["mac"] as? [String: Any] {
            c.macURL = (mac["url"] as? String).flatMap(URL.init(string:))
            c.macToken = mac["token"] as? String
            if let l = mac["label"] as? String, !l.isEmpty { c.macLabel = l }
        }
        c.bind = j["bind"] as? [String] ?? []
        c.names = j["names"] as? [String] ?? []
        if let p = j["port"] as? Int { c.port = p }
        c.push = j["push"] as? Bool ?? false
        return c
    }
}

/// This machine's own desks, for the page.
final class HubHost: InboxHost {
    let tmux = TmuxDesks()
    let machine: String
    private let signals = DoneSignal.Reader()
    private var lastSignal: [String: DoneSignal.Signal] = [:]
    private var screens: [String: (hash: Int, changed: Date)] = [:]

    let push: Bool
    init(machine: String, push: Bool) { self.machine = machine; self.push = push }

    /// "blocked", "ready", "working" or "quiet", from the agent's own signal
    /// (the done hook, see RemoteHelper.setup) and whether its screen moved.
    private func activity(_ desk: String, screen: String?) -> (String, Double?) {
        let now = Date()
        // distantPast: seen, but never seen change.
        var changed = screens[desk].flatMap { $0.changed == .distantPast ? nil : $0.changed }
        if let s = screen {
            let h = s.hashValue
            // The first look is where it stands, not a change.
            if screens[desk] == nil { screens[desk] = (h, .distantPast); changed = nil }
            else if screens[desk]?.hash != h { screens[desk] = (h, now); changed = now }
        }
        let sig = lastSignal[DoneSignal.fileName(desk)]
        if let sig, sig.at >= (changed ?? .distantPast).addingTimeInterval(-2) {
            return (sig.event == .notify ? "blocked" : "ready", sig.at.timeIntervalSince1970)
        }
        if let c = changed, now.timeIntervalSince(c) < 3 { return ("working", c.timeIntervalSince1970) }
        return ("quiet", changed?.timeIntervalSince1970)
    }

    func inboxRows() -> [Inbox.Row] {
        for s in signals.read() { lastSignal[s.desk] = s }
        return tmux.running().map { name in
            let (a, at) = activity(name, screen: tmux.screen(name, lines: 0))
            var r = Inbox.Row(name: name, group: nil, runtime: "claude", running: true, activity: a, lastOutput: at,
                              detail: lastSignal[DoneSignal.fileName(name)]?.message)
            r.machine = machine
            return r
        }
    }

    func inboxDesk(_ name: String, lines: Int) -> Inbox.DeskView? {
        guard tmux.running().contains(name), let text = tmux.screen(name, lines: lines) else { return nil }
        let (a, _) = activity(name, screen: tmux.screen(name, lines: 0))
        return Inbox.DeskView(text: text, running: true, activity: a, runtime: "claude", agent: true,
                              prompt: Prompt.parse(screen: text))
    }

    func inboxSend(_ name: String, text: String) -> RemoteOpen.Answer {
        tmux.inboxSend(name, text: text) { blocked(name, screen: $0) }
    }

    /// Whether the agent has said it needs an answer, as of this moment.
    private func blocked(_ name: String, screen: String) -> Bool {
        for s in signals.read() { lastSignal[s.desk] = s }
        return activity(name, screen: screen).0 == "blocked"
    }

    func inboxPress(_ name: String, keys: [UInt8]) -> RemoteOpen.Answer {
        tmux.inboxPress(name, keys: keys) { blocked(name, screen: $0) }
    }

    func inboxOpen(_ name: String) -> RemoteOpen.Answer {
        tmux.running().contains(name) ? RemoteOpen.Answer(.alreadyRunning, "\(name) is running.")
                                      : RemoteOpen.Answer(.unknownDesk, "Start \(name) from the Mac; it then keeps running here.")
    }

    func inboxIcon(_ size: Int) -> Data? { nil }
    func inboxPushOn() -> Bool { push }
    func inboxPushTest(_ endpoint: String) -> String {
        guard push else { return "Notifications from the \(machine) are off: set \"push\": true in hub.json." }
        DispatchQueue.main.async { pusher.send(.test, desk: nil, waiting: 0, only: endpoint) }
        return "Sent a test notification."
    }
    func inboxStop(_ name: String) -> (ok: Bool, message: String) {
        tmux.stop(name) ? (true, "Stopped \(name).") : (false, "\(name) isn't running.")
    }
    func inboxPin(_ name: String, on: Bool) -> (ok: Bool, message: String) { (false, "Pin desks from the Mac.") }
    func inboxPhotoFolder(_ name: String) -> (folder: String?, message: String) {
        (nil, "Photos to desks on the \(machine) aren't supported yet.")
    }
    /// The desk's conversation: the newest Claude transcript titled with its
    /// name, in the folder its agent runs in (asked of tmux, kept a minute).
    private let chat = Chat.Tail()
    private var chatPaths: [String: (path: String?, at: Date)] = [:]
    func inboxChat(_ name: String, before: Int?) -> Inbox.ChatAnswer {
        if chatPaths[name].map({ Date().timeIntervalSince($0.at) > 60 }) ?? true {
            let root = NSString(string: "~/.claude/projects").expandingTildeInPath
            let path = tmux.folder(name).flatMap { cwd in
                Resume.claudeSession(named: name, cwd: cwd, root: root)
                    .map { (Resume.claudeProjectDir(for: cwd, root: root) as NSString).appendingPathComponent($0 + ".jsonl") }
            }
            chatPaths[name] = (path, Date())
        }
        guard let path = chatPaths[name]?.path else { return .none("\(name) has no conversation to show; here is its screen.") }
        let v = before.map { chat.earlier(path, vendor: "claude", before: $0) } ?? chat.read(path, vendor: "claude")
        return v.map { .chat($0) } ?? .none("\(name)'s conversation couldn't be read.")
    }
    func inboxInterrupt(_ name: String) -> (ok: Bool, message: String) {
        tmux.press(name, keys: [27]) ? (true, "Asked \(name) to stop.") : (false, "\(name) isn't running.")
    }
    func inboxThemeFamily() -> String? { nil }
    func inboxGlassesDesks() -> [String] { [] }
}

/// The Mac's phone page, reached from here.
final class MacLink {
    let base: URL, token: String, label: String
    private(set) var desks: Set<String> = []
    init(base: URL, token: String, label: String) { self.base = base; self.token = token; self.label = label }

    /// One request to the Mac's page, 4 seconds at most. Nil when it doesn't answer.
    func call(method: String, path: String, query: [String: String], headers: [String: String], body: Data, proven: Bool = true) -> Inbox.Response? {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { comps?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 4)
        req.httpMethod = method
        for (k, v) in headers where ["content-type", "x-coldfall"].contains(k) { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("\(Inbox.cookieName)=\(Inbox.cookieValue(token))", forHTTPHeaderField: "Cookie")
        if proven { req.setValue(Inbox.hubProof(token: token, method: method, path: path), forHTTPHeaderField: "X-Coldfall-Hub") }
        if method == "POST" { req.httpBody = body }
        let done = DispatchSemaphore(value: 0)
        var out: Inbox.Response?
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let h = resp as? HTTPURLResponse {
                var headers: [(String, String)] = []
                if let t = h.value(forHTTPHeaderField: "Content-Type") { headers.append(("Content-Type", t)) }
                out = Inbox.Response(status: h.statusCode, headers: headers, body: data ?? Data())
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 5)
        return out
    }

    /// The Mac's desk list, each tagged with the Mac; remembers which desks are the Mac's.
    func list() -> (desks: [[String: Any]], notices: [Any], decisions: [Any])? {
        guard let r = call(method: "GET", path: "/api/desks", query: [:], headers: [:], body: Data()), r.status == 200,
              let j = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] else { return nil }
        let ds = (j["desks"] as? [[String: Any]] ?? []).map { d -> [String: Any] in var d = d; d["machine"] = label; return d }
        desks = Set(ds.compactMap { $0["name"] as? String })
        return (ds, j["notices"] as? [Any] ?? [], j["decisions"] as? [Any] ?? [])
    }
}

let configPath = (Limits.configDir as NSString).appendingPathComponent("hub.json")
let config = Config.load(CommandLine.arguments.firstIndex(of: "--config").map { CommandLine.arguments[$0 + 1] } ?? configPath)
guard let token = Inbox.token() else { print("coldfall-hub: couldn't make the page's key"); exit(1) }
let host = HubHost(machine: config.machine, push: config.push)
let pusher = PhonePush()
let mac = config.macURL.flatMap { u in config.macToken.map { MacLink(base: u, token: $0, label: config.macLabel) } }

/// This machine's Tailscale addresses, from `tailscale ip -4`.
func tailscaleIPs() -> [String] {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["tailscale", "ip", "-4"]
    let o = Pipe(); p.standardOutput = o; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return [] }
    let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init).filter(Inbox.isTailscale)
}
// A test run (COLDFALL_INBOX_TEST_PORT) listens on 127.0.0.1 only, never on
// this machine's real Tailscale address.
let bind = Inbox.testPort != nil ? [] : (config.bind.isEmpty ? tailscaleIPs() : config.bind).filter { $0 != "127.0.0.1" }
let allowed = bind + ["127.0.0.1", "localhost"] + config.names
// One request at a time through the host, as the Mac's main thread does.
let gateLock = NSLock()

func handle(_ r: Inbox.Request) -> Inbox.Response {
    // The desk a request is about, if any.
    let fields = r.method == "POST" ? Inbox.fields(r.body) : [:]
    let desk = r.query["desk"] ?? fields["desk"]
    if let mac, let d = desk, mac.desks.contains(d), !host.tmux.running().contains(d) {
        switch Inbox.gate(r, token: token, allowedHosts: allowed) {
        case .denied(let resp): return resp
        case .setCookie: break
        case .allowed:
            if Inbox.faceIDRoutes.contains(r.path), let no = Inbox.needsFaceID(fields) { return no }
            // The proof says Face ID was checked here. With no passkey here,
            // it wasn't, so the Mac is left to ask for its own; nor for a page
            // that doesn't ask, so one missing from the list can't slip by.
            return mac.call(method: r.method, path: r.path, query: r.query, headers: r.headers, body: r.body,
                            proven: PhoneKey.required && Inbox.faceIDRoutes.contains(r.path))
                ?? .json(["message": "The \(mac.label) didn't answer. It may be asleep or away."], status: 503)
        }
    }
    gateLock.lock()
    var resp = Inbox.respond(r, token: token, allowedHosts: allowed, host: host)
    gateLock.unlock()
    // The desk list: this machine's and the Mac's together.
    if r.method == "GET", r.path == "/api/desks", resp.status == 200, let mac,
       var j = (try? JSONSerialization.jsonObject(with: resp.body)) as? [String: Any], let m = mac.list() {
        j["desks"] = (j["desks"] as? [[String: Any]] ?? []) + m.desks
        j["notices"] = (j["notices"] as? [Any] ?? []) + m.notices
        j["decisions"] = (j["decisions"] as? [Any] ?? []) + m.decisions
        let headers = resp.headers
        resp = .json(j)
        resp.headers += headers.filter { $0.0 != "Content-Type" }
    }
    return resp
}

var servers: [SocketServer] = []
for ip in bind + ["127.0.0.1"] {
    let port = UInt16(ip == "127.0.0.1" ? Int(Inbox.localPort) : config.port)
    let s = SocketServer(address: ip, port: port, handler: handle)
    if s.start() { servers.append(s); print("coldfall-hub: serving \(config.machine)'s desks on \(ip):\(s.port)") }
    else { print("coldfall-hub: couldn't listen on \(ip):\(port)") }
}
guard !servers.isEmpty else { exit(1) }
if let mac { print("coldfall-hub: adding the \(mac.label)'s desks from \(mac.base.absoluteString)") }

// Notifications: every few seconds, every desk's activity (this machine's
// and the Mac's); a desk that starts needing you, or finishes, tells the
// phones that subscribed here. One round at a time.
var alerts = HubAlerts()
if config.push {
    print("coldfall-hub: notifications on")
    let tick = DispatchQueue(label: "coldfall.hub.alerts")
    func round() {
        gateLock.lock()
        var now: [String: String] = [:]
        for r in host.inboxRows() { now[r.name] = r.activity }
        gateLock.unlock()
        for d in mac?.list()?.desks ?? [] { if let n = d["name"] as? String, let a = d["activity"] as? String { now[n] = a } }
        let waiting = now.values.filter { $0 == "blocked" }.count
        for c in alerts.changes(now) {
            DispatchQueue.main.async { pusher.send(c.kind, desk: c.desk, waiting: max(waiting, 1)) }
        }
        tick.asyncAfter(deadline: .now() + 4, execute: round)
    }
    tick.async(execute: round)
}
dispatchMain()
