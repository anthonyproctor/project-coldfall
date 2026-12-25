import AppKit
import ColdfallCore

/// The controller's side of the inbox: desks, screens, and the same rules
/// `coldfall-cli send` follows. Always on the main thread.
extension Controller: InboxHost {
    static func activityWord(_ a: DeskActivity?) -> String {
        switch a { case .working?: return "working"; case .ready?: return "ready"; case .blocked?: return "blocked"; default: return "quiet" }
    }

    func inboxRows() -> [Inbox.Row] {
        desks.filter { !$0.hidden }.map { d in
            let s = sessions[d.name]
            let running = s?.started ?? false
            return Inbox.Row(name: d.name, group: d.group, runtime: d.runtime, running: running,
                             activity: Controller.activityWord(s?.activity), lastOutput: s?.lastOutput?.timeIntervalSince1970,
                             detail: running ? s?.detailLine : nil, pinned: d.pinned,
                             asleep: !running && ui.sleeping.contains(d.name), memory: running ? memory[d.name] : nil)
        }
    }

    func inboxDesk(_ name: String, lines: Int) -> Inbox.DeskView? {
        guard let d = desks.first(where: { $0.name == name }), !d.hidden else { return nil }
        let s = sessions[name]
        let running = s?.started ?? false
        let asking = s?.isBlocked == true
        let state = running ? DeskState.load(name) : nil
        let prompt = asking ? s.flatMap { choices(of: $0, on: $0.screenText(lines: 60)) } : nil
        return Inbox.DeskView(text: running ? (s?.screenText(lines: lines) ?? "") : "", running: running,
                              activity: Controller.activityWord(s?.activity), runtime: d.runtime == "shell" ? "shell" : d.vendorLabel,
                              agent: running && !(s?.agentGone ?? true) && d.runtime != "shell",
                              prompt: prompt,
                              unread: asking && prompt == nil ? s.flatMap { PromptCheck.note(stamp(of: $0), read: ui.choicesRead) } : nil,
                              model: running ? state?.model : nil, effort: running ? state?.effort : nil,
                              context: running ? state?.ctxPct : nil,
                              place: d.group ?? (d.resolvedCwd as NSString).lastPathComponent)
    }

    private func inboxTarget(_ name: String) -> RemoteOpen.Target? { sessions[name]?.remoteTarget() }

    func inboxSend(_ name: String, text: String) -> RemoteOpen.Answer {
        let hidden = Set(desks.filter(\.hidden).map(\.name))
        if let no = RemoteOpen.refuseSend(name, names: desks.map(\.name), hidden: hidden, target: inboxTarget(name), text: text) {
            return no
        }
        sessions[name]?.typeOnBehalf(RemoteOpen.keystrokes(text))
        return RemoteOpen.Answer(.sent, "Sent.")
    }

    func inboxPress(_ name: String, keys: [UInt8]) -> RemoteOpen.Answer {
        if desks.first(where: { $0.name == name })?.hidden == true { return RemoteOpen.Answer(.hiddenDesk, "\(name) is hidden in Coldfall.") }
        guard let s = sessions[name], s.agentAlive() else { return RemoteOpen.Answer(.notRunning, "\(name) isn't running.") }
        guard s.isBlocked else { return RemoteOpen.Answer(.notAsking, "\(name) isn't asking anything right now.") }
        s.typeOnBehalf(keys)
        return RemoteOpen.Answer(.pressed, "Pressed.")
    }

    func inboxStop(_ name: String) -> (ok: Bool, message: String) {
        guard let d = desks.first(where: { $0.name == name }), !d.hidden else { return (false, "No such desk.") }
        guard let s = sessions[name], s.started else { return (false, "\(name) isn't running.") }
        endDesk(d)
        refreshRail()
        return (true, "Stopped \(name). Its conversation picks up when you start it again.")
    }

    func inboxPin(_ name: String, on: Bool) -> (ok: Bool, message: String) {
        guard let i = desks.firstIndex(where: { $0.name == name }), !desks[i].hidden else { return (false, "No such desk.") }
        pinDesk(i, on)
        return (true, on ? "Pinned \(name) to the top." : "Unpinned \(name).")
    }

    func inboxPhotoFolder(_ name: String) -> (folder: String?, message: String) {
        guard let d = desks.first(where: { $0.name == name }), !d.hidden else { return (nil, "No such desk.") }
        guard d.runtime != "shell" else { return (nil, "\(name) is a plain terminal, with no agent to look at a photo.") }
        // An agent on another machine can't open a file on this one.
        if let c = d.command?.trimmingCharacters(in: .whitespaces), c.hasPrefix("ssh ") || c == "ssh" {
            return (nil, "\(name) runs on another machine, so it can't open a photo saved on this Mac.")
        }
        return (d.resolvedCwd, "")
    }

    func inboxThemeFamily() -> String? { DeskConfig.themeSettings().palette }
    func inboxGlassesDesks() -> [String] { desks.filter { $0.glasses && !$0.hidden }.map(\.name) }

    func inboxInterrupt(_ name: String) -> (ok: Bool, message: String) {
        guard let d = desks.first(where: { $0.name == name }), !d.hidden else { return (false, "No such desk.") }
        guard let s = sessions[name], s.started, !s.agentGone, d.runtime != "shell" else { return (false, "\(name) isn't running an agent.") }
        // A question is answered with its own keys, never stopped by accident.
        guard !s.isBlocked else { return (false, "\(name) is asking you something. Answer it instead.") }
        guard s.activity == .working else { return (false, "\(name) isn't working on anything.") }
        s.typeOnBehalf([27])
        return (true, "Asked \(name) to stop.")
    }

    /// The desk's conversation for the phone (see Chat). Finding which
    /// transcript is the desk's reads files, so it happens off the main
    /// thread, once a minute at most per desk; following it reads only
    /// what it gained.
    func inboxChat(_ name: String, before: Int?) -> Inbox.ChatAnswer {
        guard let d = desks.first(where: { $0.name == name }), !d.hidden else { return .none("No such desk.") }
        guard d.runtime == "claude" || d.runtime == "codex" else { return .none("Only Claude and Codex desks have a conversation to show.") }
        let known = chatSources[name]
        if known == nil || Date().timeIntervalSince(known!.at) > 60, !chatFinding.contains(name) {
            chatFinding.insert(name)
            let desk = d
            let remoteHome = d.host.flatMap { remote.home($0) }
            DispatchQueue.global(qos: .userInitiated).async {
                var path: String?
                if let h = desk.host {
                    // On another machine: its mirrored transcript (RemoteLink).
                    if let home = remoteHome, desk.runtime == "claude" {
                        let cwd = RemoteHelper.absolute(desk.cwd ?? "~", home: home)
                        let root = RemoteHelper.mirrorRoot(host: h)
                        path = Resume.claudeSession(named: desk.conversation ?? desk.name, cwd: cwd, root: root)
                            .map { (Resume.claudeProjectDir(for: cwd, root: root) as NSString).appendingPathComponent($0 + ".jsonl") }
                    }
                } else if desk.runtime == "claude" { path = Reopen.claude(desk)?.path }
                else { path = Transcripts.codex(folder: desk.resolvedCwd, limit: 200).first?.path }
                DispatchQueue.main.async { [weak self] in
                    self?.chatFinding.remove(name)
                    self?.chatSources[name] = (path, Date())
                }
            }
        }
        guard let k = known else { return .loading }
        // Nothing found last time and a fresh look under way: wait for it
        // rather than tell the page there's nothing.
        guard let path = k.path else { return chatFinding.contains(name) ? .loading : .none("\(name) has no conversation yet.") }
        let vendor = d.runtime
        // Quick reads here; a first look or a page further back is read in
        // the background and handed over on the page's next ask.
        let job = path + "#" + (before.map(String.init) ?? "")
        if let done = chatDone.removeValue(forKey: job) {
            return done.map { .chat($0) } ?? .none("\(name)'s conversation couldn't be read.")
        }
        if before == nil, chatTail.isQuick(path, vendor: vendor) {
            guard let v = chatTail.read(path, vendor: vendor) else { return .none("\(name)'s conversation couldn't be read.") }
            return .chat(v)
        }
        if !chatJobs.contains(job) {
            chatJobs.insert(job)
            let tail = chatTail
            DispatchQueue.global(qos: .userInitiated).async {
                let v = before.map { tail.earlier(path, vendor: vendor, before: $0) } ?? tail.read(path, vendor: vendor)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.chatJobs.remove(job)
                    // Pages back nobody came back for.
                    if self.chatDone.count >= 20 { self.chatDone.removeAll() }
                    // A first look is kept by the reader itself; a page back is handed over once.
                    if before != nil { self.chatDone[job] = v } else if v == nil { self.chatDone[job] = .some(nil) }
                    self.chatTail.keep(Set(self.chatSources.values.compactMap(\.path)))
                }
            }
        }
        return .loading
    }

    func inboxOpen(_ name: String) -> RemoteOpen.Answer {
        let running = Set(sessions.filter { $0.value.started || $0.value.resolving || $0.value.holding }.keys)
        let a = RemoteOpen.decide(name, names: desks.map(\.name), hidden: Set(desks.filter(\.hidden).map(\.name)), running: running)
        if a.outcome == .started { openRemotely(name, show: false) }
        return a
    }

    // MARK: - as an app on a phone

    /// The mark (the two pipes of the app's icon) on a square with no
    /// corners of its own: a phone's Home Screen cuts the corners itself, and
    /// the Mac icon's rounded tile would sit inside that as a tile in a tile.
    func inboxIcon(_ size: Int) -> Data? {
        // Drawn once per size: anyone on the tailnet can ask for it without
        // the link, and each drawing is work on the main thread.
        if let png = Controller.inboxIcons[size] { return png }
        let png = drawInboxIcon(size)
        Controller.inboxIcons[size] = png
        return png
    }
    static var inboxIcons: [Int: Data] = [:]

    private func drawInboxIcon(_ size: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let whole = NSRect(x: 0, y: 0, width: size, height: size)
        NSGradient(starting: NSColor(srgbRed: 0.094, green: 0.094, blue: 0.110, alpha: 1),
                   ending: NSColor(srgbRed: 0.172, green: 0.172, blue: 0.192, alpha: 1))?.draw(in: whole, angle: 90)
        // The svg draws on 1024 with the tile 834 wide; here the tile is the
        // whole square, so the mark grows by the same ratio about the middle.
        let k = CGFloat(size) / 834
        func pipe(x: CGFloat, top: CGFloat) -> NSBezierPath {
            let r = NSRect(x: (x - 512) * k + CGFloat(size) / 2, y: (512 - (top + 430)) * k + CGFloat(size) / 2,
                           width: 87 * k, height: 430 * k)
            return NSBezierPath(roundedRect: r, xRadius: 43.5 * k, yRadius: 43.5 * k)
        }
        NSColor(srgbRed: 0.416, green: 0.804, blue: 0.388, alpha: 1).setFill()
        // Spaced as in the app's own icon (a pipe's width apart).
        pipe(x: 382, top: 251).fill()
        pipe(x: 555, top: 343).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    func inboxPushOn() -> Bool { ui.pushOn }

    func inboxPushTest(_ endpoint: String) -> String {
        guard ui.pushOn else { return "Phone notifications are off in Coldfall's Settings on the Mac." }
        phonePush.send(.test, desk: nil, waiting: 0, only: endpoint)
        return "Sent. It should arrive in a few seconds."
    }

    // MARK: - on and off

    func applyInbox() {
        if ui.inboxOn, !CommandLine.arguments.contains("--snapshot") {
            if inboxServer == nil {
                inboxServer = InboxServer(host: self)
                // Settings shows the https link once Tailscale has answered.
                inboxServer?.onFacts = { NotificationCenter.default.post(name: .coldfallInboxFacts, object: nil) }
            }
            let now = Inbox.tailscaleAddresses() + ["127.0.0.1"]
            // A port held by something else is tried again after a while, not
            // every five seconds (see InboxServer.shouldStart).
            if inboxServer?.shouldStart(addresses: now) == true { inboxServer?.start() }
        } else {
            inboxServer?.stop()
        }
    }
}
