// Splits — more than one terminal per desk.
//
// A desk is one agent. Real work wants a second view of the same directory:
// the agent in one pane, a shell in the other to look at what it just did.
//
// Panes are NOT desks, and the difference is the whole design. A desk is
// configured, named, metered and durable. A pane is a way of looking at one,
// has no config, and dies with the window. Pane 0 runs the desk's own command;
// every other pane is a plain login shell in the same cwd.
//
// One orientation per desk rather than a nested tree. Nesting doubles the
// interaction surface — which pane splits which way, how focus traverses,
// where a new pane lands — to serve a layout nobody has asked for yet. If
// somebody does, it is an issue with a thumbs-up on it.

import AppKit
import SwiftTerm
import ColdfallCore

// MARK: - knowing a desk answered

// `DeskActivity` and its timing live in ColdfallCore, under test.

/// A terminal that reports when its process writes something.
///
/// `dataReceived` is the only honest signal available. A CLI does not announce
/// "I have finished answering"; all that reaches us is bytes, so "finished"
/// has to be inferred from bytes stopping.
final class DeskTerminalView: LocalProcessTerminalView {
    var onOutput: (() -> Void)?
    /// Something was sent into the desk: a keystroke, a paste, a drop.
    var onInput: (([UInt8]) -> Void)?
    /// The program reported its status over OSC 7501 (see ProgramStatus).
    var onStatus: ((ProgramStatus.Report) -> Void)?
    /// A plain terminal notification (OSC 9, 99, 777), as its message.
    var onNotice: ((String) -> Void)?
    /// ⌘-click on a line (see PaneTerminal.onCommandClick).
    var onCommandClick: ((String, Int) -> Bool)?
    /// The shell said a command failed (see CommandFix).
    var onCommandFailed: ((CommandFix.Report) -> Void)?

    /// Listen for the shell hook's OSC 7502, on every pane.
    func listenForFailures() {
        getTerminal().registerOscHandler(code: CommandFix.osc) { [weak self] data in
            guard let r = CommandFix.parse(String(decoding: data, as: UTF8.self)) else { return }
            self?.onCommandFailed?(r)
        }
    }
    /// A ⌘-click that opened a file: its mouse-up is ours too.
    private var tookClick = false

    /// The screen cell under a point: row from the top of what is shown, and column.
    private func cell(at p: NSPoint) -> (row: Int, col: Int)? {
        let t = getTerminal()
        guard t.rows > 0, t.cols > 0 else { return nil }
        let h = getOptimalFrameSize().height / CGFloat(t.rows)
        let w = ("M" as NSString).size(withAttributes: [.font: font]).width
        guard h > 0, w > 0 else { return nil }
        let row = Int((bounds.height - p.y) / h), col = Int(p.x / w)
        guard row >= 0, row < t.rows, col >= 0, col < t.cols else { return nil }
        return (row, col)
    }

    override func mouseDown(with e: NSEvent) {
        tookClick = false
        if e.modifierFlags.contains(.command), let take = onCommandClick,
           let c = cell(at: convert(e.locationInWindow, from: nil)),
           let line = getTerminal().getLine(row: c.row)?.translateToString(trimRight: true),
           take(line, c.col) {
            tookClick = true
            return
        }
        super.mouseDown(with: e)
    }
    override func mouseUp(with e: NSEvent) {
        if tookClick { tookClick = false; return }
        super.mouseUp(with: e)
    }

    /// How far back a desk's screen goes. SwiftTerm keeps 500 lines unless
    /// told otherwise, which is a few screens of an agent's answer: too little
    /// to scroll back through, here or from the phone. Each line costs its
    /// width in cells, so about 5 to 8 MB for a desk that has filled it.
    static let scrollback = 2000

    /// Listen for OSC 7501. Called once the terminal exists.
    func listenForStatus() {
        getTerminal().changeScrollback(DeskTerminalView.scrollback)
        getTerminal().registerOscHandler(code: 7501) { [weak self] data in
            guard let r = ProgramStatus.parse(String(decoding: data, as: UTF8.self)) else { return }
            self?.onStatus?(r)
        }
        // Plain terminal notifications, from agents that speak neither the
        // hook nor 7501 (see TerminalNotice).
        for code in [9, 99, 777] {
            getTerminal().registerOscHandler(code: code) { [weak self] data in
                guard let m = TerminalNotice.message(code: code, payload: String(decoding: data, as: UTF8.self)) else { return }
                self?.onNotice?(m)
            }
        }
    }

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        onOutput?()
    }

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        if !quiet { onInput?(Array(data)) }
        super.send(source: source, data: data)
    }

    /// Typed by Coldfall itself (a desk's launch line): not you, not a question.
    private var quiet = false
    func sendQuietly(_ text: String) {
        quiet = true
        send(txt: text)
        quiet = false
    }

    // MARK: - getting a file INTO the conversation
    //
    // SwiftTerm has no drag support at all, so dropping a file on a desk did
    // nothing. Every real terminal inserts the path instead, and in a tool
    // built for talking to agents that is not a nicety: showing an agent a
    // screenshot means handing it a path, and there was no way to produce one
    // without leaving the app.

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        urls(from: sender).isEmpty ? [] : .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !urls(from: sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let paths = urls(from: sender).map { ShellPath.escape(DeskTerminalView.stable($0).path) }
        guard !paths.isEmpty else { return false }
        // A trailing space, so a second drop does not glue two paths together
        // and so the path is finished as an argument either way.
        send(txt: paths.joined(separator: " ") + " ")
        window?.makeFirstResponder(self)
        return true
    }

    /// A dropped file that macOS is about to delete gets copied somewhere it
    /// will not.
    ///
    /// Dragging the floating screenshot thumbnail hands over a path inside
    /// .../TemporaryItems/NSIRD_screencaptureui_*, which macOS removes within
    /// seconds. The path was typed correctly and was already dead by the time
    /// anything read it — reported as two screenshots that simply vanished.
    /// Anything under the per-user temp tree is treated the same way, since
    /// none of it is promised to survive.
    static func stable(_ url: URL) -> URL {
        let p = url.path
        let temp = NSTemporaryDirectory()
        let doomed = p.contains("/TemporaryItems/") || p.contains("NSIRD_screencaptureui")
            || (!temp.isEmpty && p.hasPrefix(temp))
        guard doomed else { return url }

        let dir = NSString(string: "~/.local/share/coldfall/pasted").expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Down to the millisecond, plus a few random letters: two pastes or
        // drops in the same second each keep their own file.
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        let tag = String(UUID().uuidString.prefix(4)).lowercased()
        // Keep the original name's extension; drop macOS's narrow no-break
        // spaces and ordinary spaces so the pasted path needs no escaping.
        let ext = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        let dest = URL(fileURLWithPath: dir)
            .appendingPathComponent("dropped-\(f.string(from: Date()))-\(tag)\(ext)")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            return url          // copy failed: the original is still better than nothing
        }
    }

    private func urls(from sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Paste, with one addition: an IMAGE on the clipboard becomes a file and
    /// the path is pasted instead.
    ///
    /// cmd-ctrl-shift-4 puts a screenshot on the clipboard and nowhere else, so
    /// without this the fastest way to capture something is also the one way
    /// you cannot hand it to an agent. Text pasting is untouched.
    override func paste(_ sender: Any) {
        guard let path = DeskTerminalView.imageFileFromClipboard() else {
            super.paste(sender)
            return
        }
        send(txt: ShellPath.escape(path) + " ")
    }

    /// Write a clipboard image to disk and return its path. Nil when the
    /// clipboard holds no image, which is the ordinary case.
    static func imageFileFromClipboard() -> String? {
        let pb = NSPasteboard.general
        // A file COPIED in Finder is already a path; let normal paste have it.
        if pb.canReadObject(forClasses: [NSURL.self],
                            options: [.urlReadingFileURLsOnly: true]) { return nil }
        guard let img = NSImage(pasteboard: pb),
              let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }

        let dir = NSString(string: "~/.local/share/coldfall/pasted").expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Down to the millisecond, plus a few random letters: two pastes or
        // drops in the same second each keep their own file.
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        let tag = String(UUID().uuidString.prefix(4)).lowercased()
        let path = (dir as NSString)
            .appendingPathComponent("pasted-\(f.string(from: Date()))-\(tag).png")
        guard (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return nil }
        return path
    }

    // Path escaping lives in ColdfallCore/ShellPath, under test.
}

// MARK: - a pane

/// A single terminal inside a desk, wrapped in a box that can show focus.
final class Pane {
    /// The terminal that draws this pane: SwiftTerm, or Ghostty's.
    let terminal: PaneTerminal
    let box: PaneBox
    /// Pane 0 runs the desk's CLI. The rest are shells, and closing one is free.
    let isAgent: Bool
    private(set) var started = false
    /// Running through a holder, so it outlives Coldfall (see Holder).
    private(set) var held = false
    private var heldDesk: String?

    /// How the agent pane starts. `reattach` finds it already running.
    enum Hold { case none, fresh, reattach }

    /// The holder that ships beside the app, if this bundle has one.
    static var holderPath: String? {
        guard let dir = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let p = dir.appendingPathComponent("coldfall-holder").path
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    /// Which terminal new desks get: Ghostty's when Settings asks for it
    /// and this build has it, otherwise SwiftTerm.
    static var wantsGhostty = false

    init(isAgent: Bool, ghostty: Bool = false) {
        self.isAgent = isAgent
        terminal = PaneTerminals.make(isAgent: isAgent, ghostty: ghostty)
        box = PaneBox(term: terminal.view)
        terminal.onCommandFailed = { [weak self] r in self?.failed(r) }
    }

    // MARK: a fix for a mistyped command

    /// On while Settings has it on (see CommandFix).
    static var fixesOn = true
    /// What is offered under the pane now, for Tab.
    private var fix: String?
    /// Watches keys only while a fix is showing.
    private var keyMonitor: Any?
    deinit { if let m = keyMonitor { NSEvent.removeMonitor(m) } }

    private func failed(_ r: CommandFix.Report) {
        guard Pane.fixesOn else { return }
        let out = CommandFix.output(rows: terminal.liveRows(), command: r.command)
        let commands = Pane.commands(path: r.path).union(r.aliases).union(CommandFix.builtins)
        let s = CommandFix.suggest(r, output: out, commands: commands, dirs: Pane.dirs(in:))
        if ProcessInfo.processInfo.environment["COLDFALL_FIX_DEBUG"] != nil {
            print("fix: status \(r.status), \(s == nil ? "no fix" : "fix: \(s!)")")
            fflush(stdout)
        }
        setFix(s)
    }

    private func setFix(_ s: String?) {
        fix = s
        box.showFix(s)
        if s == nil {
            if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        } else if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self else { return e }
                // Only keys meant for this pane's terminal.
                guard let v = e.window?.firstResponder as? NSView, v === self.terminal.view || v.isDescendant(of: self.terminal.view)
                else { return e }
                return self.keyForFix(e) ? nil : e
            }
        }
    }

    /// Tab takes the fix onto the line (it is never run for you); Esc puts
    /// it away; any other key puts it away and goes on to the shell.
    private func keyForFix(_ e: NSEvent) -> Bool {
        guard let f = fix else { return false }
        setFix(nil)
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if e.keyCode == 48, mods.isEmpty { terminal.send(text: f); return true }
        if e.keyCode == 53 { return true }
        return false
    }

    /// The programs on a PATH, read once per PATH.
    private static var programCache: (path: String, names: Set<String>)?
    static func commands(path: String) -> Set<String> {
        if let c = programCache, c.path == path { return c.names }
        let names = CommandFix.programs(path: path)
        programCache = (path, names)
        return names
    }

    static func dirs(in folder: String) -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return [] }
        return names.filter { n in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: (folder as NSString).appendingPathComponent(n), isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// End this pane's shell and everything running in it. The tree is read
    /// before the terminal lets go of the shell, or there is no root to find.
    func end() {
        if held, let d = heldDesk {
            // The holder owns the tree; it ends it the same way, then exits,
            // and the attach in this terminal goes with it. If the holder
            // can't be reached, the tree is ended directly, so nothing runs
            // on unseen to be started a second time.
            let shell = Holder.heldPid(desk: d)
            let t = terminal
            DispatchQueue.global(qos: .userInitiated).async {
                if Holder.end(desk: d) { return }
                if let p = shell { ProcessTree.end(ProcessTree.descendants(of: p, in: ProcessTree.read())) }
                DispatchQueue.main.async { t.terminate() }
            }
            return
        }
        // The process table is read off the main thread; the terminal lets go
        // of the shell only after, or there'd be no tree to find.
        let root = terminal.shellPid ?? 0
        let t = terminal
        DispatchQueue.global(qos: .userInitiated).async {
            let tree = root > 0 ? ProcessTree.descendants(of: root, in: ProcessTree.read()) : []
            DispatchQueue.main.async { t.terminate() }
            ProcessTree.end(tree)
        }
    }

    /// Launch the process. `command` is nil for a shell pane, which just lands
    /// in the directory and waits.
    func start(desk: Desk, command: String?, hold: Hold = .none) {
        guard !started else { return }
        started = true

        if hold != .none, let holder = Pane.holderPath {
            held = true
            heldDesk = desk.name
            if hold == .fresh, let command { paintStarting(desk: desk, command: command) }
            KeeperHost.ensure()
            terminal.start(executable: holder, args: ["attach", desk.name, "--", "/bin/zsh", "-l"], desk: desk,
                           extraEnv: ["COLDFALL_HOLDER_DIR=\(Holder.root)"] + (KeeperHost.available ? ["\(Keeper.envKey)=1"] : []), held: desk.name)
            // Already running: it carries on where it was, nothing to type.
            if hold == .reattach { return }
            typeLaunch(desk: desk, command: command)
            return
        }

        if let command { paintStarting(desk: desk, command: command) }

        terminal.start(executable: "/bin/zsh", args: ["-l"], desk: desk, extraEnv: [], held: nil)
        typeLaunch(desk: desk, command: command)
    }

    /// The held shell's pid when held, else this terminal's own shell.
    var shellPid: Int32? {
        if held, let d = heldDesk { return Holder.heldPid(desk: d) }
        return terminal.shellPid
    }

    /// Follow a rename of the desk this pane holds, once its socket moved.
    func renamed(to name: String) { if held { heldDesk = name } }

    /// A CLI can take several seconds to boot. Paint something immediately,
    /// written straight to the view rather than through the pty, so a blank
    /// screen never reads as "nothing happened".
    private func paintStarting(desk: Desk, command: String) {
        terminal.feed(text: "\u{1b}[2J\u{1b}[H"
            + "\u{1b}[36m●\u{1b}[0m starting \u{1b}[1m\(desk.name)\u{1b}[0m\r\n"
            + "\u{1b}[2m  \(command)\r\n"
            + "  in \(desk.resolvedCwd)\u{1b}[0m\r\n\r\n")
    }

    private func typeLaunch(desk: Desk, command: String?) {
        // Land in the desk's directory, then launch its CLI. No `clear` here —
        // wiping the screen would throw away the only feedback there is.
        // Quoted whole: a folder name can hold ; $() or a newline, and only
        // escaping spaces let those run as commands.
        let dir = Shell.quote(desk.resolvedCwd)
        var command = command
        if Pane.fixesOn, let hook = Pane.fixDir, let c = command {
            let login = ProcessInfo.processInfo.environment["SHELL"].map { $0.hasSuffix("/zsh") }
                ?? (getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell).hasSuffix("/zsh") } ?? false)
            command = CommandFix.keepingHook(c, dir: hook, original: ProcessInfo.processInfo.environment["ZDOTDIR"], loginIsZsh: login)
        }
        let line = command.map { "cd \(dir) && \($0)\n" } ?? "cd \(dir)\n"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.terminal.sendQuietly(line)
        }
    }

    /// Coldfall hands its own environment to every desk, so anything the app
    /// inherited is inherited again by the agent. CLAUDECODE marks "you are
    /// already inside a Claude Code session" and makes a nested one refuse to
    /// start — which happens whenever Coldfall is launched from a terminal that
    /// is itself running an agent. Scrub it rather than depending on how the app
    /// was launched.
    /// What must not reach a desk from Coldfall's own environment.
    static let poison = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID",
                         "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_BRIDGE_SESSION_ID",
                         "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
                         "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_PID", "CLAUDE_EFFORT"]

    static func environment(for desk: Desk) -> [String] {
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.removeAll { entry in poison.contains(where: { entry.hasPrefix($0 + "=") }) }
        return env + additions(for: desk)
    }

    /// The folder holding the hook's .zshenv, once it is written.
    static var fixDir: String?

    /// Write the hook where new shells will find it. Nil if it can't be.
    static func installFixHook() {
        let dir = NSString(string: "~/.local/share/coldfall/shell/zsh").expandingTildeInPath
        let file = dir + "/.zshenv"
        if (try? String(contentsOfFile: file, encoding: .utf8)) != CommandFix.zshenv {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? CommandFix.zshenv.write(toFile: file, atomically: true, encoding: .utf8)
        }
        fixDir = (try? String(contentsOfFile: file, encoding: .utf8)) == CommandFix.zshenv ? dir : nil
    }

    /// What Coldfall adds to a desk's environment, as "KEY=value".
    static func additions(for desk: Desk) -> [String] {
        var env: [String] = []
        // Hooks and desk-scoped behaviour key off this, same as the shell wrapper.
        env.append("CLAUDE_DESK=\(desk.name)")
        env.append("COLDFALL=1")
        // SwiftTerm passes on only a few variables; a shell desk's
        // `exec $SHELL -l` needs this one. The person's login shell.
        if let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell { env.append("SHELL=\(String(cString: sh))") }
        // For a desk whose own command starts Claude: the trimmed servers,
        // for it to pass on (see McpTrim). Built-in desks get the flag directly.
        if let s = McpTrim.settingsJSON(off: desk.mcpOff) { env.append("\(McpTrim.envKey)=\(s)") }
        // The desk's model, the same way (see DeskModel).
        if let m = DeskModel.env(desk) { env.append(m) }
        // The hook that says when a command failed (see CommandFix): this
        // zsh reads Coldfall's .zshenv first, which hands back to your own.
        if fixesOn, let dir = Pane.fixDir {
            if let mine = ProcessInfo.processInfo.environment["ZDOTDIR"] { env.append("COLDFALL_ZDOTDIR_ORIG=\(mine)") }
            env.append("ZDOTDIR=\(dir)")
        }
        return env
    }
}

// MARK: - the pane card

/// What a pane header's buttons ask for. The controller does the work, on
/// the pane the button belongs to (it takes focus first).
enum PaneAction { case splitRight, splitDown, zoom, close, helpers }

/// A pane's own header, as Herdr heads each pane:
///
///   ✳ work   Claude · ~/Code/work          ○    ⊟ ⊞ ✕
///
/// The agent pane names the desk and its vendor; a shell pane says shell.
final class PaneHeader: NSView {
    static let height: CGFloat = 28
    var onAction: ((PaneAction) -> Void)?

    private let iconView = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let sub = NSTextField(labelWithString: "")
    let mark = MarkView()
    private let right = PaneHeader.button("rectangle.split.2x1", tip: "Split right  ⌘D")
    private let down = PaneHeader.button("rectangle.split.1x2", tip: "Split down  ⇧⌘D")
    private let close = PaneHeader.button("xmark", tip: "Close pane  ⌘W")
    private let zoom = PaneHeader.button("arrow.up.left.and.arrow.down.right", tip: "Zoom this pane  ⇧⌘↩")
    /// How full the conversation is ("ctx 62%"), from 60% up.
    private let gauge = NSTextField(labelWithString: "")
    /// "2 helpers working": the desk's helper agents (Helpers), to open.
    private let helpersButton = NSButton(title: "", target: nil, action: nil)
    private var info = NSStackView()
    private var buttons = NSStackView()
    /// The buttons show while the pointer is over the card (Herdr's rule):
    /// a row of icons on every pane, all the time, is noise.
    var hovering = false { didSet { if hovering != oldValue { buttons.animator().alphaValue = hovering ? 1 : 0 } } }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        right.target = self; right.action = #selector(splitR)
        down.target = self; down.action = #selector(splitD)
        close.target = self; close.action = #selector(closeP)
        zoom.target = self; zoom.action = #selector(zoomP)
        gauge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        gauge.setContentCompressionResistancePriority(.required, for: .horizontal)
        helpersButton.isBordered = false
        helpersButton.font = .systemFont(ofSize: 11, weight: .medium)
        helpersButton.imagePosition = .imageLeading
        helpersButton.imageHugsTitle = true
        helpersButton.target = self; helpersButton.action = #selector(helpersP)
        helpersButton.isHidden = true
        helpersButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        info = NSStackView(views: [helpersButton, gauge])
        info.orientation = .horizontal
        info.spacing = 8
        info.detachesHiddenViews = true
        title.lineBreakMode = .byTruncatingTail
        sub.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        buttons = NSStackView(views: [right, down, zoom, close])
        buttons.orientation = .horizontal
        buttons.spacing = 0
        buttons.alphaValue = 0
        for v in [iconView, title, sub, info, mark, buttons] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),
            title.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 7),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            sub.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 8),
            sub.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            info.leadingAnchor.constraint(greaterThanOrEqualTo: sub.trailingAnchor, constant: 8),
            info.centerYAnchor.constraint(equalTo: centerYAnchor),
            mark.leadingAnchor.constraint(equalTo: info.trailingAnchor, constant: 8),
            mark.centerYAnchor.constraint(equalTo: centerYAnchor),
            buttons.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            buttons.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        subGone = sub.widthAnchor.constraint(equalToConstant: 0)
        restyle()
    }
    required init?(coder: NSCoder) { nil }

    // In a narrow card (several desks side by side) the name matters most:
    // the folder and the split buttons give it their room.
    private var subGone: NSLayoutConstraint!
    private var narrow = false
    override func layout() {
        let n = bounds.width < 300
        if n != narrow {
            narrow = n
            sub.isHidden = n; subGone.isActive = n
            right.isHidden = n; down.isHidden = n
        }
        super.layout()
    }

    /// The conversation's fullness. Quiet under 60%; orange, then red.
    func setContext(_ pct: Double?) {
        guard let p = pct, ContextGauge.level(p) != .fine else { gauge.stringValue = ""; gauge.toolTip = nil; return }
        gauge.stringValue = ContextGauge.text(p)
        gauge.textColor = ContextGauge.level(p) == .full ? .systemRed : .systemOrange
        gauge.toolTip = ContextGauge.level(p) == .full
            ? "This conversation is nearly full. The agent will compact it soon; a fresh start or /compact now keeps its answers sharp."
            : "This conversation is filling up."
    }

    func set(icon: NSImage?, title t: String, detail: String, panes: Int, zoomed: Bool = false, canClose: Bool? = nil) {
        iconView.image = icon
        title.stringValue = t
        sub.stringValue = detail
        zoom.isHidden = panes < 2
        zoom.image = NSImage(systemSymbolName: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             accessibilityDescription: "Zoom")
        zoom.toolTip = zoomed ? "Show all panes  ⇧⌘↩" : "Zoom this pane  ⇧⌘↩"
        // Closing the last pane would leave a desk with no terminal; beside
        // another desk, it takes this desk off the screen instead.
        let closable = canClose ?? (panes > 1)
        close.isEnabled = closable
        close.alphaValue = closable ? 1 : 0.35
        if panes < 2 { close.toolTip = closable ? "Take this desk off the screen (it keeps running)" : "Close pane  ⌘W" }
        else { close.toolTip = "Close pane  ⌘W" }
    }

    func restyle() {
        let ui = Theme.ui
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = ui.text
        sub.font = .systemFont(ofSize: 11.5)
        sub.textColor = ui.dimText
        for b in [right, down, zoom, close] { b.contentTintColor = ui.dimText }
        mark.needsDisplay = true
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        // A hairline between the header and the terminal.
        Theme.ui.border.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    // Dragging a header moves its desk: dropped on another desk on screen,
    // the two change places. A click still only focuses.
    var onDrag: ((_ windowPoint: NSPoint, _ dropped: Bool) -> Void)?
    private var downAt: NSPoint?
    private var dragging = false
    override func mouseDown(with e: NSEvent) { downAt = e.locationInWindow; dragging = false }
    override func mouseDragged(with e: NSEvent) {
        guard let d = downAt else { return }
        let p = e.locationInWindow
        if !dragging, hypot(p.x - d.x, p.y - d.y) > 6 { dragging = true; NSCursor.closedHand.push() }
        if dragging { onDrag?(p, false) }
    }
    override func mouseUp(with e: NSEvent) {
        if dragging { NSCursor.pop(); onDrag?(e.locationInWindow, true) }
        downAt = nil; dragging = false
    }

    @objc private func splitR() { onAction?(.splitRight) }
    @objc private func splitD() { onAction?(.splitDown) }
    @objc private func closeP() { onAction?(.close) }
    @objc private func zoomP() { onAction?(.zoom) }
    @objc private func helpersP() { onAction?(.helpers) }

    /// The helpers button: its words, and whether one is still working; nil hides it.
    func setHelpers(_ label: String?, working: Bool) {
        guard let label else { helpersButton.isHidden = true; return }
        let tint: NSColor = working ? .systemGreen : .secondaryLabelColor
        helpersButton.image = NSImage(systemSymbolName: working ? "person.2.fill" : "person.2", accessibilityDescription: "helpers")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium).applying(.init(paletteColors: [tint])))
        helpersButton.attributedTitle = NSAttributedString(string: " " + label, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: working ? NSColor.labelColor : NSColor.secondaryLabelColor])
        helpersButton.toolTip = "The helper agents this desk handed work to. Click to watch what each is doing."
        helpersButton.isHidden = false
    }

    private static func button(_ symbol: String, tip: String) -> NSButton {
        let b = NSButton()
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        b.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        b.imagePosition = .imageOnly
        b.isBordered = false
        b.bezelStyle = .inline
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 24).isActive = true
        b.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }
}

/// One pane as a card: rounded, its own header, a small gap around it so the
/// window's chrome shows between panes. With more than one pane the focused
/// card is outlined and the others dim a little (Ghostty's
/// unfocused-split-opacity: the eye finds the bright pane first).
final class PaneBox: NSView {
    /// The gap from the card to the edge of its slot; two slots side by side
    /// make twice this between cards.
    static let gap: CGFloat = 4
    var showsFocus = false { didSet { if showsFocus != oldValue { restyle() } } }
    var focused = true { didSet { if focused != oldValue { restyle() } } }
    let header = PaneHeader()
    private let card = NSView()
    /// The desk's own colour: the card's outline and a wash on its header
    /// and background, so the pane says which desk it is without being read.
    var tint: String? { didSet { if tint != oldValue { restyle() } } }
    private weak var term: NSView?
    /// A fix for the command that just failed (see Pane.failed).
    private let fixLabel = NSTextField(labelWithString: "")
    private let fixPill = NSView()

    /// Show a fix in grey at the foot of the card, or put it away.
    func showFix(_ s: String?) {
        guard let s else { fixPill.isHidden = true; return }
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let t = NSMutableAttributedString(string: "Tab  ", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor])
        t.append(NSAttributedString(string: s, attributes: [.font: mono, .foregroundColor: NSColor.labelColor]))
        t.append(NSAttributedString(string: "    esc", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor]))
        fixLabel.attributedStringValue = t
        fixLabel.toolTip = "Tab puts this on the line for you to check and run. Esc or any other key puts it away."
        fixPill.toolTip = fixLabel.toolTip
        fixPill.isHidden = false
    }

    init(term: NSView) {
        super.init(frame: .zero)
        self.term = term
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        card.wantsLayer = true
        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer?.cornerRadius = 9
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 1
        addSubview(card)
        card.addSubview(header)
        card.addSubview(term)
        fixPill.translatesAutoresizingMaskIntoConstraints = false
        fixPill.wantsLayer = true
        fixPill.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.94).cgColor
        fixPill.layer?.cornerRadius = 7
        fixPill.layer?.borderWidth = 1
        fixPill.layer?.borderColor = NSColor.separatorColor.cgColor
        fixPill.isHidden = true
        fixLabel.translatesAutoresizingMaskIntoConstraints = false
        fixLabel.lineBreakMode = .byTruncatingMiddle
        fixLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fixPill.addSubview(fixLabel)
        card.addSubview(fixPill)

        // Text butting against the frame is the first thing that makes a
        // terminal feel cheap, and the card rather than the terminal owns the
        // gap so the terminal's own background still fills it.
        let cfg = DeskConfig.themeSettings()
        let x = CGFloat(cfg.padX), y = CGFloat(cfg.padY)
        let g = Self.gap
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: g),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -g),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: g),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -g),
            header.topAnchor.constraint(equalTo: card.topAnchor),
            header.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            term.topAnchor.constraint(equalTo: header.bottomAnchor, constant: y),
            term.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -y),
            term.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: x),
            term.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -x),
            fixPill.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            fixPill.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            fixPill.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: 12),
            fixLabel.leadingAnchor.constraint(equalTo: fixPill.leadingAnchor, constant: 10),
            fixLabel.trailingAnchor.constraint(equalTo: fixPill.trailingAnchor, constant: -10),
            fixLabel.topAnchor.constraint(equalTo: fixPill.topAnchor, constant: 5),
            fixLabel.bottomAnchor.constraint(equalTo: fixPill.bottomAnchor, constant: -5),
        ])
        restyle()
    }
    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { header.hovering = true }
    override func mouseExited(with e: NSEvent) { header.hovering = false }

    func restyle() {
        let ui = Theme.ui
        layer?.backgroundColor = ui.sidebar.cgColor
        card.layer?.backgroundColor = DeskTint.wash(Theme.current().skin.terminal.background, tint).cgColor
        let lit = showsFocus && focused
        if let t = DeskTint.color(tint) {
            // Its own colour all the time; brighter and thicker with focus.
            card.layer?.borderColor = t.withAlphaComponent(lit || !showsFocus ? 0.9 : 0.45).cgColor
            card.layer?.borderWidth = lit ? 2 : 1.5
            header.layer?.backgroundColor = t.withAlphaComponent(0.16).cgColor
        } else {
            card.layer?.borderColor = (lit ? NSColor.controlAccentColor.withAlphaComponent(0.75) : ui.border).cgColor
            card.layer?.borderWidth = lit ? 1.5 : 1
            header.layer?.backgroundColor = NSColor.clear.cgColor
        }
        alphaValue = (showsFocus && !focused) ? 0.78 : 1.0
        header.restyle()
    }
}

/// The desks on screen: one, or several side by side in a grid (see
/// `DeskGrid` in the core for the shape).
///
/// Laid out by hand rather than with NSSplitView, which takes a pane added
/// later for a collapsed one and gives it no width. With two desks the
/// boundary between them drags; double-click it for even halves again.
final class DeskGridView: NSView {
    private(set) var cells: [NSView] = []
    /// The first desk's share of the width while two are shown.
    private(set) var ratio: CGFloat = 0.5
    override var isFlipped: Bool { true }
    private let highlight = NSView()

    /// The cell a dragged desk would change places with, outlined.
    var dropTarget: Int? { didSet { if dropTarget != oldValue { placeHighlight() } } }

    func set(_ views: [NSView]) {
        for v in cells where !views.contains(where: { $0 === v }) { v.removeFromSuperview() }
        for v in views where v.superview !== self {
            v.translatesAutoresizingMaskIntoConstraints = true
            v.autoresizingMask = []
            addSubview(v)
        }
        if views.count != cells.count { ratio = 0.5 }
        cells = views
        dropTarget = nil
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: self)
    }

    private var frames: [NSRect] {
        DeskGrid.frames(count: cells.count, width: Double(bounds.width), height: Double(bounds.height),
                        split: Double(ratio))
    }

    override func layout() {
        super.layout()
        for (v, f) in zip(cells, frames) { v.frame = f }
        // Each cell's contents are pinned to it with constraints, and those
        // were solved before the frames above changed: solve again, or a
        // desk keeps its old size under its neighbour.
        for v in cells { v.needsLayout = true; v.layoutSubtreeIfNeeded() }
        placeHighlight()
    }
    override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); needsLayout = true }

    private func placeHighlight() {
        guard let i = dropTarget, cells.indices.contains(i) else { highlight.removeFromSuperview(); return }
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 8
        highlight.layer?.borderWidth = 2
        highlight.layer?.borderColor = NSColor.controlAccentColor.cgColor
        highlight.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        highlight.frame = cells[i].frame.insetBy(dx: 4, dy: 4)
        addSubview(highlight, positioned: .above, relativeTo: nil)
    }

    /// The cell under a point in the window, if any.
    func cell(at windowPoint: NSPoint) -> Int? {
        let p = convert(windowPoint, from: nil)
        return cells.firstIndex { $0.frame.contains(p) }
    }

    // With two desks, the few points either side of the boundary belong to
    // the drag that resizes them.
    private var grip: NSRect? {
        guard cells.count == 2 else { return nil }
        return NSRect(x: cells[0].frame.maxX - 4, y: 0, width: 8, height: bounds.height)
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
        if let g = grip, let sv = superview, g.contains(convert(p, from: sv)) { return self }
        let hit = super.hitTest(p)
        return hit === highlight ? nil : hit
    }
    override func resetCursorRects() { if let g = grip { addCursorRect(g, cursor: .resizeLeftRight) } }
    override func mouseDown(with e: NSEvent) {
        guard grip != nil else { return super.mouseDown(with: e) }
        if e.clickCount == 2 { ratio = 0.5; needsLayout = true; window?.invalidateCursorRects(for: self) }
    }
    override func mouseDragged(with e: NSEvent) {
        guard grip != nil, bounds.width > 0 else { return }
        ratio = convert(e.locationInWindow, from: nil).x / bounds.width
        needsLayout = true
    }
    override func mouseUp(with e: NSEvent) { window?.invalidateCursorRects(for: self) }
}

/// The split view that holds a desk's cards. No divider line: the gap
/// between cards is the divider, and still drags.
final class CardSplitView: NSSplitView {
    override var dividerColor: NSColor { .clear }
}

// MARK: - a desk's panes

/// One live desk: its panes, which one has focus, and the split view holding them.
final class DeskSession {
    /// A var so a rename reaches a desk that is already running. The launch
    /// command was read when it started, so the running process is unaffected.
    var desk: Desk { didSet { if desk.color != oldValue.color { applyColor() } } }

    /// The desk's colour on every pane: terminal wash, card outline, header.
    func applyColor() {
        for p in panes {
            p.terminal.applyTheme(wash: desk.color)
            p.box.tint = desk.color
            p.box.restyle()
        }
    }
    /// Every pane reports process exit to the same delegate, so a shell pane
    /// closing is handled the same way the agent's own exit is.
    weak var processDelegate: LocalProcessTerminalViewDelegate? {
        didSet { for p in panes { p.terminal.exitDelegate = processDelegate } }
    }
    private(set) var panes: [Pane] = []
    private(set) var focused = 0
    /// Columns when vertical, rows when not. Set by the first split and kept.
    private(set) var isVertical = true

    /// The view to put on screen. A single pane is shown bare; a split view is
    /// only introduced once there is something to divide.
    let container = CardSplitView()

    init(desk: Desk) {
        self.desk = desk
        container.translatesAutoresizingMaskIntoConstraints = false
        container.dividerStyle = .thin
        container.isVertical = true
        // Ghostty's terminal learns a desk's state from its holder, so it is
        // only for a desk whose holder's socket path fits; the rest keep SwiftTerm.
        usesGhostty = Pane.wantsGhostty && PaneTerminals.hasGhostty && Pane.holderPath != nil
            && Holder.fits(Holder.socketPath(desk: desk.name))
        panes.append(Pane(isAgent: true, ghostty: usesGhostty))
        rebuild()
        wireOutput()
    }

    /// The agent's terminal — where a routed command goes, regardless of which
    /// pane the user happens to be looking at.
    var agent: PaneTerminal { panes[0].terminal }
    /// Drawn by Ghostty's terminal, and so always through a holder.
    let usesGhostty: Bool
    /// A pane's program ended (for a terminal with no delegate of its own).
    static var onPaneExit: ((NSView) -> Void)?

    /// Inferring "finished" from output stopping is fiddly enough to be worth
    /// testing, so the rule lives in ColdfallCore rather than here.
    private var activityState = ActivityState()

    var isVisible: Bool {
        get { activityState.visible }
        set {
            if activityState.visible, !newValue { hiddenScreen = screen() }
            activityState.setVisible(newValue)
        }
    }

    /// The screen as it was when the desk went out of view.
    private var hiddenScreen: [String]?
    /// Whether this burst of hidden output has been checked against it.
    private var screenChecked = false

    func noteOutput() { activityState.noteOutput(); screenChecked = false }
    func noteInput(_ bytes: [UInt8], from term: PaneTerminal?) {
        activityState.noteInput()
        // A shell split beside the agent isn't asking the agent anything.
        guard term === agent else { return }
        // A prompt sent to an agent that wasn't mid-question starts a turn.
        // (Enter on a permission prompt is an answer, part of the same turn.)
        let startsTurn = ActivityState.isSubmit(bytes) && !activityState.needsYou
            && (activityState.draftOpen || bytes.count > 1)      // typed then Enter, or sent whole
        activityState.noteTyping(bytes)
        if ActivityState.isSubmit(bytes) { activityState.noteAsked() }
        if startsTurn { onTurnStart?() }
    }

    /// Whether the agent is really there: started, its pane not closed, and
    /// something still running under the pane's shell. An agent that exited
    /// (or crashed) leaves a bare shell, and typing into that runs commands.
    /// Reads the process table: call it for an action, not on a timer.
    func agentAlive() -> Bool {
        guard started, !agentGone, desk.runtime != "shell", let shell = panes[0].shellPid else { return false }
        // Who has the terminal: the shell at its prompt means no agent,
        // whatever was left running in the background or suspended.
        return ProcessTree.runsForeground(shell: shell, foreground: ProcessTree.foregroundGroup(of: shell))
    }

    /// What a send, an ask or the inbox may do with this desk right now.
    func remoteTarget() -> RemoteOpen.Target {
        RemoteOpen.Target(running: started, agent: agentAlive(), blocked: isBlocked, draft: holdsDraft)
    }

    /// Stopped on a question for you (see ActivityState.needsYou).
    var isBlocked: Bool { activityState.needsYou }
    /// You're partway through typing a message into the agent.
    var holdsDraft: Bool { activityState.holdsDraft() }
    /// You sent it something and haven't seen the answer.
    var isWorkingOnAsked: Bool { activityState.asked }
    /// Whether the done hook speaks for this desk.
    var isSignaled: Bool { activityState.signaled }
    var alertEvent: Date? { activityState.alertEvent }
    var endedAsked: Bool { activityState.endedAsked }
    /// When it said it needs you, while that still stands.
    var askedAt: Date? { activityState.needsYou ? activityState.alertEvent : nil }
    /// Its agent has gone on past the question asked at `since` (see MovedOn).
    func agentMovedOn(since: Date) {
        guard askedAt == since else { return }
        activityState.noteResumed()
        reason = nil
    }
    var turnEndedAt: Date? { activityState.turnEndedAt }

    /// The agent pane as text, scrollback included, the last `lines` rows.
    func screenText(lines: Int) -> String {
        RemoteOpen.lastLines(agent.screenText(), lines: lines)
    }

    /// Type into the agent as if from the keyboard. Goes the same road as
    /// a keystroke, so it counts as asking and a finished turn turns green.
    func typeOnBehalf(_ bytes: [UInt8]) {
        agent.send(bytes: bytes)
    }

    /// The agent terminal's live screen as text, wherever you have scrolled
    /// to. See ScreenChange.liveRows.
    func screen() -> [String] {
        agent.liveRows()
    }

    /// Once a desk has gone quiet and would show as waiting: if its screen
    /// is what it was when you left, the output was a repaint, not news.
    func dropRepaint() {
        // The agent's own word needs no second opinion from the screen.
        guard !activityState.signaled else { return }
        guard !screenChecked, case .ready = activity, let before = hiddenScreen else { return }
        screenChecked = true
        let fresh = ScreenChange.newLines(before: before, after: screen())
        if fresh.isEmpty { markSeen() } else { ScreenChange.logGreen(desk: desk.name, lines: fresh) }
    }
    func markSeen() { activityState.markSeen() }
    func notePeeked() { activityState.notePeeked() }
    func noteSignal(_ event: DoneSignal.Event, message: String? = nil, kind: String? = nil) {
        activityState.noteSignal(event)
        // Why it is waiting, kept only while it waits.
        reason = event == .notify ? DeskDetail.reason(message: message, kind: kind) : nil
    }
    /// You sent the agent a prompt: the moment to remember the folder as
    /// it was, for "what did this turn change".
    var onTurnStart: (() -> Void)?
    /// The folder at the start of the current turn, as a git tree.
    var turnBase: String?
    /// The agent's own words for why it stopped (hook or OSC 7501).
    private(set) var reason: String?
    /// What the agent's terminal title says it is doing, cleaned up.
    var title: String?
    /// The dim line for the desk list.
    var detailLine: String? { DeskDetail.line(blocked: isBlocked, reason: reason, title: title) }
    func markUnread() { activityState.markUnread() }

    /// What the rail should draw right now.
    var activity: DeskActivity { activityState.activity() }
    /// When this desk last wrote anything, for the rail's "2m".
    var lastOutput: Date? { activityState.lastOutput }
    /// When a key last went into the agent.
    var lastKey: Date? { activityState.keyAt }
    var focusedPane: Pane { panes[min(focused, panes.count - 1)] }
    var started: Bool { panes[0].started }

    /// Every pane's process id, for measuring the desk's memory.
    var pids: [Int32] { panes.compactMap { $0.started ? $0.shellPid : nil } }
    /// The agent runs through a holder and will outlive Coldfall.
    var isHeld: Bool { panes[0].held }

    /// End every pane's process. The session is finished after this.
    func terminateAll() {
        ended = true
        for p in panes where p.started { p.end() }
    }

    /// Finding the conversation to reopen reads session files, which can be
    /// many on a busy Mac, so it happens off the main thread. A desk stopped
    /// in the meantime is not started when the answer comes back.
    private(set) var resolving = false
    private var ended = false

    /// Waiting on the person: whether to resume or start fresh. Nothing
    /// starts while this is set, so a second click can't start it twice.
    var holding = false
    /// The agent pane exited while a shell pane stayed. What's left is a
    /// shell, not the agent, whatever agentTerm now points at.
    var agentGone = false { didSet { if agentGone, !oldValue { activityState.noteResumed(); reason = nil; title = nil } } }

    /// Settings' "Keep desks running when Coldfall quits" (off unless turned
    /// on); a desk's own keep_running wins. Mirrors UIState.keepDesksRunning.
    static var keepGlobal = false

    /// How the agent pane should start: back onto a holder that is still
    /// running, a new holder, or no holder at all.
    private var hold: Pane.Hold {
        guard Pane.holderPath != nil else { return .none }
        let sock = Holder.socketPath(desk: desk.name)
        guard Holder.fits(sock) else { return .none }
        if Holder.isAlive(sock) { return .reattach }
        // A Ghostty desk always has a holder: that is where its state comes from.
        return usesGhostty || desk.keepsRunning(global: DeskSession.keepGlobal) ? .fresh : .none
    }

    /// The holder's socket moves with a rename; the pane follows it.
    func followRename(to name: String) { panes[0].renamed(to: name) }


    /// The name the desk was started under. The agent's CLAUDE_DESK, and so
    /// its done signals, keep it through a rename until the desk restarts.
    private(set) var launchName: String?

    func startIfNeeded() {
        guard !started, !resolving, !holding else { return }
        let d = desk
        if hold == .reattach {
            // A replay of what it said while Coldfall was closed is not news,
            // but where it stands once the replay is over is: a question it
            // asked meanwhile is still waiting.
            activityState.mute(for: 3)
            startPanes(nil, hold: .reattach)
            let name = d.name
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
                let logged = DoneSignal.last(desk: self?.launchName ?? name, since: Date().addingTimeInterval(-86_400))?.event
                self?.activityState.endMute(logged: logged)
            }
            return
        }
        guard d.resumesItself else { startPanes(d.startCommand); return }
        resolving = true
        DispatchQueue.global(qos: .userInitiated).async {
            let cmd = d.resumingLaunchCommand()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.resolving = false
                if !self.ended { self.startPanes(cmd) }
            }
        }
    }

    /// Start with a new conversation instead of the one on disk.
    func startFresh(_ command: String) {
        guard !started, !resolving, !holding, !ended else { return }
        startPanes(command)
    }

    private func startPanes(_ command: String?, hold: Pane.Hold? = nil) {
        // A held desk keeps the name it started under, even across a rename
        // and a relaunch: that's the name its hooks report.
        launchName = ((hold ?? self.hold) == .reattach ? Holder.launchName(desk: desk.name) : nil) ?? desk.name
        panes[0].start(desk: desk, command: command, hold: hold ?? self.hold)
        // A new start, not a held desk picked up again: the agent it runs is
        // whatever is installed now (see PromptCheck).
        if (hold ?? self.hold) != .reattach, command != nil {
            NotificationCenter.default.post(name: .coldfallDeskStarted, object: self)
        }
        for p in panes.dropFirst() { p.start(desk: desk, command: nil) }
    }

    /// Add a pane. The first split picks the orientation for the desk; later
    /// ones join it, because a desk has one axis rather than a tree.
    @discardableResult
    func split(vertical: Bool) -> Pane? {
        // Four is where panes stop being useful and start being a mosaic.
        guard panes.count < 4 else { return nil }
        if panes.count == 1 { isVertical = vertical; container.isVertical = vertical }
        let p = Pane(isAgent: false, ghostty: usesGhostty)
        wire(p)
        panes.insert(p, at: focused + 1)
        focused += 1
        rebuild()
        p.start(desk: desk, command: nil)
        return p
    }

    /// A shell split beside the agent with `line` typed into it: for running
    /// the vendor's own fork command next to the conversation it forks.
    @discardableResult
    func splitRunning(_ line: String) -> Bool {
        guard let p = split(vertical: panes.count == 1 ? true : isVertical) else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak p] in p?.terminal.sendQuietly(line + "\n") }
        return true
    }

    /// For --snapshot --split: a second pane, its shell never started.
    func addPaneForPicture() {
        if panes.count == 1 { isVertical = true; container.isVertical = true }
        panes.append(Pane(isAgent: false))
        focused = 0
        rebuild()
    }

    /// Close a pane, killing its process. Refuses the last one — a desk with no
    /// terminal is managed from the desk list, not from here.
    @discardableResult
    func closeFocused() -> Bool {
        guard panes.count > 1 else { return false }
        let p = panes.remove(at: focused)
        // Closing the agent's own pane leaves only shells: nothing may be
        // sent "to the agent" from now on, or it would run as a command.
        if p.isAgent { agentGone = true }
        p.end()
        p.box.removeFromSuperview()
        focused = min(focused, panes.count - 1)
        rebuild()
        return true
    }

    func focus(_ i: Int) {
        guard panes.indices.contains(i) else { return }
        focused = i
        // Zoomed, moving focus moves the zoom.
        if zoomed { rebuild() } else { markFocus() }
    }

    /// One pane filling the desk, the others still running behind it.
    private(set) var zoomed = false
    func toggleZoom() {
        guard panes.count > 1 || zoomed else { return }
        zoomed.toggle()
        rebuild()
    }

    /// Move focus by one, wrapping. `cmd-[` and `cmd-]`.
    func cycleFocus(_ delta: Int) {
        guard panes.count > 1 else { return }
        focus((focused + delta + panes.count) % panes.count)
    }


    func drop(view: NSView) {
        guard let i = panes.firstIndex(where: { $0.terminal.view === view }) else { return }
        guard panes.count > 1 else { return }   // the desk itself dying is handled above
        panes[i].box.removeFromSuperview()
        panes.remove(at: i)
        focused = min(focused, panes.count - 1)
        rebuild()
    }

    /// Any pane writing counts as the desk writing — a shell pane finishing a
    /// build is as worth knowing about as the agent answering.
    private func wireOutput() {
        for p in panes { wire(p) }
        // Its title is its own word for what it is working on.
        agent.onTitle = { [weak self] t in
            guard let s = self, !s.agentGone else { return }
            s.title = DeskDetail.title(t, desk: s.desk.name, runtime: s.desk.runtime)
        }
        // The agent's own word about itself, as the done hook would say it.
        agent.onNotice = { [weak self] m in
            // The agent's own hook or 7501 says it better; this is for
            // agents with neither.
            guard let s = self, !s.isSignaled else { return }
            s.noteSignal(TerminalNotice.event(m), message: m)
        }
        agent.onStatus = { [weak self] r in
            guard let s = self else { return }
            if let e = ProgramStatus.event(r) { s.noteSignal(e, message: r.message, kind: r.kind) }
            else if r.id.isEmpty, r.state == "working" { s.activityState.noteResumed() }
            // The program's own title for what it is doing, when it sends one.
            if r.id.isEmpty, !r.title.isEmpty { s.title = DeskDetail.title(r.title, desk: s.desk.name, runtime: s.desk.runtime) }
        }
    }

    /// Any pane's output, input and exit, to this desk.
    private func wire(_ p: Pane) {
        p.terminal.exitDelegate = processDelegate
        p.terminal.onOutput = { [weak self] in self?.noteOutput() }
        p.terminal.onInput = { [weak self, weak t = p.terminal] b in self?.noteInput(b, from: t) }
        p.terminal.onExit = { [weak t = p.terminal] in if let v = t?.view { DeskSession.onPaneExit?(v) } }
        // ⌘-click a file name the desk printed: it opens in the reader; a
        // folder's name opens a shell there (or the desk already in it). Names
        // are looked up in the shell's own folder (after a cd), then the desk's.
        p.terminal.onCommandClick = { [weak self, weak t = p.terminal] line, col in
            guard let self, self.desk.host == nil,
                  let token = FileLink.token(in: line, at: col) else { return false }
            let dirs = [t?.shellPid.flatMap(FileLink.cwd(of:)), self.desk.resolvedCwd].compactMap { $0 }
            guard let target = FileLink.resolve(token, in: dirs, home: NSHomeDirectory()) else { return false }
            DeskSession.onOpenFile?(target)
            return true
        }
    }
    /// A file ⌘-clicked in a desk's terminal, for the reader.
    static var onOpenFile: ((FileLink.Target) -> Void)?

    private func rebuild() {
        for v in container.arrangedSubviews { container.removeArrangedSubview(v); v.removeFromSuperview() }
        if panes.count < 2 { zoomed = false }
        for (i, p) in panes.enumerated() {
            if !zoomed || i == focused { container.addArrangedSubview(p.box) }
            p.box.header.onDrag = { [weak self] pt, dropped in
                guard let self else { return }
                DeskSession.onHeaderDrag?(self, pt, dropped)
            }
            p.box.header.onAction = { [weak self, weak p] a in
                guard let self, let p, let i = self.panes.firstIndex(where: { $0 === p }) else { return }
                self.focus(i)
                DeskSession.onPaneAction?(self, a)
            }
        }
        markFocus()
        refreshHeaders()
        applyColor()
    }

    /// The pane headers' buttons go to the controller, which owns splitting
    /// and closing (and the window's first responder).
    static var onPaneAction: ((DeskSession, PaneAction) -> Void)?
    /// A pane header dragged: where the pointer is in the window, and
    /// whether it was let go there.
    static var onHeaderDrag: ((DeskSession, NSPoint, Bool) -> Void)?

    /// On screen next to other desks. Then the focus outline shows which
    /// desk the keys go to, even with one pane each.
    private(set) var paired = false
    private(set) var isKey = true
    /// One of several on screen: its last pane's close button takes it off screen.
    private(set) var isBeside = false
    func setPair(_ paired: Bool, key: Bool, beside: Bool = false) {
        guard paired != self.paired || key != isKey || beside != isBeside else { return }
        self.paired = paired; isKey = key; isBeside = beside
        markFocus()
        refreshHeaders()
    }

    /// Name each pane: the agent pane by its desk and vendor, shells as shell.
    func refreshHeaders() {
        var path = (desk.resolvedCwd as NSString).abbreviatingWithTildeInPath
        // The branch, when it isn't main: which desks are off on their own.
        if let b = GitTail.branch(folder: desk.resolvedCwd) { path += "  \u{2387} " + b }
        let shellIcon = NSImage(systemSymbolName: "terminal", accessibilityDescription: "shell")
        for p in panes {
            if p.isAgent, desk.runtime != "shell" {
                p.box.header.set(icon: VendorIcon.image(runtime: desk.runtime, icon: desk.icon, size: 14),
                                 title: desk.name, detail: "\(desk.claudeAccount()?.vendor ?? AgentOffer.shortName(desk.runtime)) · \(path)", panes: panes.count, zoomed: zoomed,
                                 canClose: panes.count > 1 || isBeside)
                p.box.header.setContext(DeskState.load(desk.name)?.ctxPct)
            } else {
                p.box.header.set(icon: shellIcon, title: p.isAgent ? desk.name : "shell",
                                 detail: path, panes: panes.count, zoomed: zoomed, canClose: panes.count > 1 || isBeside)
                p.box.header.mark.mark = .none
            }
        }
    }

    /// The agent pane's helpers button (Helpers); nil hides it.
    func setHelpers(_ label: String?, working: Bool) {
        guard let p = panes.first, p.isAgent, desk.runtime != "shell" else { return }
        p.box.header.setHelpers(label, working: working)
    }

    /// The agent pane's state mark, from the same status as the desk list.
    func setMark(_ m: Mark) {
        guard let p = panes.first, p.isAgent, desk.runtime != "shell", !agentGone else { return }
        p.box.header.mark.mark = m
    }

    private func markFocus() {
        let many = panes.count > 1 || paired
        for (i, p) in panes.enumerated() {
            p.box.showsFocus = many
            p.box.focused = (i == focused) && (isKey || !paired)
        }
    }
}
