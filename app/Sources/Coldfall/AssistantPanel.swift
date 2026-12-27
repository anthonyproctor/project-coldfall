import AppKit
import Carbon.HIToolbox
import ColdfallCore

/// A shortcut that works in every app. macOS gives these out without any
/// permission: it hands over this one combination and nothing else typed.
final class GlobalKey {
    struct Choice: Equatable { let id: String, title: String, code: UInt32, mods: UInt32 }
    static let choices = [
        Choice(id: "option+space", title: "Option Space", code: UInt32(kVK_Space), mods: UInt32(optionKey)),
        Choice(id: "control+option+space", title: "Control Option Space", code: UInt32(kVK_Space), mods: UInt32(controlKey | optionKey)),
        Choice(id: "shift+command+space", title: "Shift Command Space", code: UInt32(kVK_Space), mods: UInt32(shiftKey | cmdKey)),
        Choice(id: "option+y", title: "Option Y", code: UInt32(kVK_ANSI_Y), mods: UInt32(optionKey)),
    ]
    static func choice(_ id: String) -> Choice { choices.first { $0.id == id } ?? choices[0] }

    private var key: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var press: (() -> Void)?

    /// False when macOS wouldn't give it out.
    @discardableResult func set(_ c: Choice?, _ f: @escaping () -> Void) -> Bool {
        if let k = key { UnregisterEventHotKey(k); key = nil }
        guard let c else { return true }
        GlobalKey.press = f
        if GlobalKey.handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, _, _ in DispatchQueue.main.async { GlobalKey.press?() }; return noErr }, 1, &kind, nil, &GlobalKey.handler)
        }
        return RegisterEventHotKey(c.code, c.mods, EventHotKeyID(signature: 0x436C6466, id: 1), GetEventDispatcherTarget(), 0, &key) == noErr
    }
}

/// Where you ask the yeti: a black panel that drops from the notch, or from
/// the top of whichever screen the pointer is on. It takes the keys without
/// bringing Coldfall forward, so the app you were in is still there after.
final class AssistantPanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        var onEsc: (() -> Void)?
        override func cancelOperation(_ sender: Any?) { onEsc?() }
    }

    var session: (() -> Assistant.Session?)?
    var name = "Soot" { didSet { box.placeholderString = "Ask \(name) anything" } }
    var openDesk: ((String) -> Void)?
    var deskNamed: ((String) -> String?)?
    /// What the one in the notch does meanwhile.
    enum Pose { case away, listening, thinking, answered }
    var onPose: ((Pose) -> Void)?

    private var panel: KeyPanel?
    private let root = NSView()
    private let face = NSImageView()
    private let asked = AssistantPanel.text("", 12.5, .semibold, NSColor(white: 0.66, alpha: 1))
    private let answer = AssistantPanel.text("", 15, .regular, .white)
    private let busy = AssistantPanel.text("", 13, .semibold, NSColor(srgbRed: 0.56, green: 0.76, blue: 1, alpha: 1))
    private let foot = AssistantPanel.text("", 11.5, .medium, NSColor(white: 0.55, alpha: 1))
    private let box = NSTextField()
    private let boxBack = NSView()
    private let copyBtn = NSButton(), openBtn = NSButton(), stopBtn = NSButton()
    private let column = NSStackView()
    private var live: Assistant.Session?
    private var began = Date(), looked: [String] = [], said = "", desk: String?
    private var top = NSPoint.zero
    static let width: CGFloat = 520

    var isOpen: Bool { panel?.isVisible == true }

    private static func text(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: size, weight: w); l.textColor = c
        l.preferredMaxLayoutWidth = width - 44
        return l
    }

    override init() {
        super.init()
        root.appearance = NSAppearance(named: .darkAqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = .black; root.layer?.cornerRadius = 24; root.layer?.cornerCurve = .continuous
        box.isBordered = false; box.drawsBackground = false; box.focusRingType = .none
        box.font = .systemFont(ofSize: 15); box.textColor = .white; box.delegate = self
        box.placeholderString = "Ask \(name) anything"
        box.cell?.usesSingleLineMode = true; box.cell?.isScrollable = true
        box.setAccessibilityLabel("Ask")
        boxBack.wantsLayer = true
        boxBack.layer?.backgroundColor = NSColor(white: 0.13, alpha: 1).cgColor; boxBack.layer?.cornerRadius = 20
        box.translatesAutoresizingMaskIntoConstraints = false; boxBack.translatesAutoresizingMaskIntoConstraints = false
        boxBack.addSubview(box)
        for (b, t, a) in [(copyBtn, "Copy", #selector(copyIt)), (openBtn, "Open", #selector(openIt)), (stopBtn, "Stop", #selector(stopIt))] {
            b.title = t; b.target = self; b.action = a; b.bezelStyle = .rounded; b.controlSize = .regular
        }
        face.image = DripView.portrait
        face.imageScaling = .scaleProportionallyUpOrDown
        answer.isSelectable = true; answer.maximumNumberOfLines = 18
        asked.maximumNumberOfLines = 2
        let buttons = NSStackView(views: [stopBtn, openBtn, copyBtn]); buttons.spacing = 8
        for v in [face, asked, answer, busy, buttons, boxBack, foot] { column.addArrangedSubview(v) }
        column.orientation = .vertical; column.alignment = .leading; column.spacing = 9
        column.setHuggingPriority(.required, for: .vertical)
        column.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(column)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: Self.width),
            column.topAnchor.constraint(equalTo: root.topAnchor, constant: 18), column.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            column.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22), column.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            face.heightAnchor.constraint(equalToConstant: 46), face.widthAnchor.constraint(equalToConstant: 52),
            boxBack.widthAnchor.constraint(equalTo: column.widthAnchor), boxBack.heightAnchor.constraint(equalToConstant: 40),
            box.leadingAnchor.constraint(equalTo: boxBack.leadingAnchor, constant: 16), box.trailingAnchor.constraint(equalTo: boxBack.trailingAnchor, constant: -16),
            box.centerYAnchor.constraint(equalTo: boxBack.centerYAnchor)])
        lay()
    }

    // MARK: opening and closing

    func toggle() { isOpen ? close() : open() }

    func open() {
        guard let ready = live ?? session?() else {
            live = nil; asked.stringValue = ""; said = "This needs Claude Code on this Mac. Settings, Agents says how to install it."; answer.stringValue = said
            show(); return
        }
        if live == nil {
            live = ready
            ready.onEvent = { [weak self] e in self?.heard(e) }
        }
        // Started while you type, so the first answer doesn't wait for it.
        ready.warm()
        show()
    }

    private func show() {
        let p = panel ?? make()
        let at = NSEvent.mouseLocation
        let s = NSScreen.screens.first { $0.frame.contains(at) } ?? NSScreen.main ?? NSScreen.screens[0]
        let n = DripWindow.notch().flatMap { s.frame.contains(CGPoint(x: $0.midX, y: $0.midY)) ? $0 : nil }
        // At the notch he is there already; anywhere else he comes along.
        face.isHidden = n != nil
        top = n.map { NSPoint(x: $0.midX, y: $0.minY - 4) } ?? NSPoint(x: s.frame.midX, y: s.visibleFrame.maxY - 6)
        lay(); place()
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(box)
        pose()
    }

    func close() {
        panel?.orderOut(nil)
        pose()
    }

    /// Turned off, or its settings changed: what it remembers goes too.
    func end() { live?.stop(); live = nil; close() }

    /// Somewhere else was clicked. What it is working on carries on, and is
    /// here when you come back.
    func windowDidResignKey(_ n: Notification) { close() }

    private func make() -> KeyPanel {
        let p = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.hidesOnDeactivate = false; p.canHide = false; p.isMovable = false
        p.contentView = root; p.delegate = self
        p.onEsc = { [weak self] in self?.close() }
        panel = p
        return p
    }

    private func lay() {
        let asking = live?.isAsking == true
        asked.isHidden = asked.stringValue.isEmpty
        answer.isHidden = answer.stringValue.isEmpty
        busy.isHidden = !asking || !answer.stringValue.isEmpty
        stopBtn.isHidden = !asking
        openBtn.isHidden = asking || desk == nil
        copyBtn.isHidden = asking || said.isEmpty
        copyBtn.superview?.isHidden = stopBtn.isHidden && openBtn.isHidden && copyBtn.isHidden
        if let d = desk { openBtn.title = "Open \(d)" }
        if asked.stringValue.isEmpty { foot.stringValue = "He can look things up, not change them. Each question uses your Claude plan. Esc closes." }
        foot.isHidden = foot.stringValue.isEmpty
    }

    private func place() {
        guard let p = panel else { return }
        root.layoutSubtreeIfNeeded()
        let h = root.fittingSize.height
        p.setFrame(NSRect(x: top.x - Self.width / 2, y: top.y - h, width: Self.width, height: h), display: true)
    }

    private func pose() {
        if live?.isAsking == true { onPose?(.thinking) } else { onPose?(isOpen ? .listening : .away) }
    }

    // MARK: asking

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(NSResponder.insertNewline(_:)) { ask(); return true }
        if s == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }

    private func ask() {
        let q = box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let s = live, !s.isAsking else { return }
        box.stringValue = ""
        asked.stringValue = q; answer.stringValue = ""; said = ""; looked = []; foot.stringValue = ""
        desk = deskNamed?(q)
        busy.stringValue = "Thinking…"
        began = Date()
        s.ask(q)
        lay(); place(); pose()
    }

    private func heard(_ e: Assistant.Event) {
        switch e {
        case .looking(let w):
            // Words before a lookup are it thinking aloud; the answer comes after.
            answer.stringValue = ""; said = ""
            if !looked.contains(w) { looked.append(w) }
            busy.stringValue = "Looking at \(w)…"
        case .text(let t):
            said += t
            answer.stringValue = Assistant.plain(said)
        case .done(let a, _):
            if !a.isEmpty { said = a; answer.stringValue = a }
            foot.stringValue = String(format: "%.0f seconds", max(1, Date().timeIntervalSince(began)))
                + (looked.isEmpty ? "" : " · looked at " + ListFormatter.localizedString(byJoining: looked))
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: said, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        lay(); place(); pose()
        if case .done = e { onPose?(.answered) }
    }

    @objc private func copyIt() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(said, forType: .string); foot.stringValue = "Copied." }
    @objc private func openIt() { if let d = desk { close(); openDesk?(d) } }
    @objc private func stopIt() {
        live?.stop()
        answer.stringValue = "Stopped."; said = ""; foot.stringValue = ""
        lay(); place(); pose()
        live?.warm()
    }

    // MARK: pictures and the self-test

    /// For a snapshot: a made-up question and answer.
    func demo(asking: Bool) -> NSView {
        asked.stringValue = "When's my call with Dana, and what do I need?"
        if asking { busy.stringValue = "Looking at your calendar…"; busy.isHidden = false; foot.stringValue = "" } else {
            said = "Tomorrow, 10:00 to 10:30, on a video call. Your call sheet is ready: she wants scope, what she can prepare herself, and dates."
            answer.stringValue = said; desk = "launch"; foot.stringValue = "11 seconds · looked at your calendar and your notes" }
        lay()
        if asking { busy.isHidden = false; stopBtn.isHidden = false; stopBtn.superview?.isHidden = false }
        face.isHidden = false
        root.setFrameSize(root.fittingSize); root.layoutSubtreeIfNeeded()
        return root
    }
    func test(_ q: String) { box.stringValue = q; ask() }
    var state: String { "open \(isOpen), key \(panel?.isKeyWindow == true), asking \(live?.isAsking == true), running \(live?.isRunning == true), busy \(busy.isHidden ? "-" : busy.stringValue), answer \(answer.stringValue), foot \(foot.stringValue), height \(Int(panel?.frame.height ?? 0))" }
}
