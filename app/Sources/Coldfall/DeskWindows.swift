import AppKit
import ColdfallCore

/// A desk in a window of its own (Open in New Window), to put on another
/// screen. The desk is the same session as in the main window, moved: its
/// agent keeps running, and it reports to the rail, Needs You and the phone
/// as before. Closing the window brings it back to the main window.
final class DeskWindow: NSObject, NSWindowDelegate {
    let name: String
    let window: NSWindow
    private(set) weak var session: DeskSession?
    /// The person closed the window (not Coldfall quitting).
    var onClose: (() -> Void)?
    /// The window moved or changed size: x, y, width, height.
    var onFrame: (([Double]) -> Void)?
    /// It became the window with the keys.
    var onKey: (() -> Void)?
    /// Closing from code: no onClose.
    private var quiet = false

    init(name: String, session: DeskSession, frame: [Double]) {
        self.name = name
        self.session = session
        window = NSWindow(contentRect: NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.setFrame(NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]), display: false)
        window.isReleasedWhenClosed = false
        window.title = name
        window.subtitle = "Project Coldfall"
        window.minSize = NSSize(width: DeskWindowPlace.least.width, height: DeskWindowPlace.least.height)
        window.tabbingMode = .disallowed
        window.delegate = self
        let box = DeskWindowBox()
        box.wantsLayer = true
        Theme.paint(box, Theme.ui.sidebar)
        window.contentView = box
        // The desk sits in a holder whose frame the box sets, as the main
        // window's grid sets its places: the desk's own fixed sizes (a pane
        // card keeps its width) stop there. Tied by constraints to the window,
        // they held it at the size the desk had before.
        let holder = box.holder
        session.container.removeFromSuperview()
        session.container.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(session.container)
        NSLayoutConstraint.activate([
            session.container.topAnchor.constraint(equalTo: holder.topAnchor),
            session.container.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            session.container.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            session.container.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
        ])
    }

    func front() {
        window.makeKeyAndOrderFront(nil)
        if let v = session?.focusedPane.terminal.view { window.makeFirstResponder(v) }
    }

    /// Close without bringing the desk back (it stopped, or was renamed away).
    func closeQuietly() {
        quiet = true
        session?.container.removeFromSuperview()
        window.close()
    }

    private var frameNumbers: [Double] {
        let f = window.frame
        return Self.numbers(f)
    }
    static func numbers(_ f: NSRect) -> [Double] {
        [f.origin.x, f.origin.y, f.size.width, f.size.height].map { (Double($0) * 2).rounded() / 2 }
    }
    func windowDidMove(_ n: Notification) { onFrame?(frameNumbers) }
    func windowDidEndLiveResize(_ n: Notification) { onFrame?(frameNumbers) }
    func windowDidBecomeKey(_ n: Notification) { onKey?() }
    func windowWillClose(_ n: Notification) {
        guard !quiet else { return }
        quiet = true
        onClose?()
    }
}

/// A desk window's content: places its holder by frame, 4 points in.
final class DeskWindowBox: NSView {
    let holder = NSView()
    override init(frame: NSRect) { super.init(frame: frame); addSubview(holder) }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        holder.frame = bounds.insetBy(dx: 4, dy: 4)
    }
}

extension Controller {
    /// The desk whose own window has the keys, if one does.
    var keyDeskWindow: DeskWindow? {
        deskWindows.values.first { $0.window.isKeyWindow }
    }

    /// Open in New Window: the desk leaves the main window (or was never in
    /// it) for one of its own, starting if it isn't running.
    func popOut(_ name: String, droppedAt point: NSPoint? = nil) {
        guard let i = deskIndex(name) else { return }
        if let w = deskWindows[name] { w.front(); return }
        let d = desks[i]
        // Off the main window first; the main window shows another desk.
        if let s = sessions[name], let k = slotIndex(of: s) {
            if slots.count > 1 {
                closeSlot(k)
            } else {
                s.container.removeFromSuperview()
                s.isVisible = false
                if visible === s { visible = nil }
                slots[keySlot].session = nil
                showAnotherInMain(except: name)
            }
        } else if waitingName == name {
            showAnotherInMain(except: name)
        }
        let s = sessions[name] ?? {
            let new = DeskSession(desk: d)
            new.processDelegate = self
            sessions[name] = new
            return new
        }()
        s.container.delegate = self
        let screens = NSScreen.screens.map { DeskWindow.numbers($0.visibleFrame) }
        let frame = point.map { DeskWindowPlace.frame(droppedAt: [Double($0.x), Double($0.y)], saved: ui.deskWindows[name], screens: screens) }
            ?? DeskWindowPlace.frame(saved: ui.deskWindows[name], screens: screens,
                                     mainWindow: DeskWindow.numbers(window.frame))
        let w = DeskWindow(name: name, session: s, frame: frame)
        w.onClose = { [weak self] in self?.deskWindowClosed(name) }
        w.onFrame = { [weak self] f in
            guard let self, self.deskWindows[name] != nil else { return }
            self.ui.deskWindows[name] = f
            self.ui.save()
        }
        w.onKey = { [weak self] in
            self?.lastVisited[name] = Date()
            self?.notifier.clear(desk: name)
        }
        deskWindows[name] = w
        ui.deskWindows[name] = frame
        ui.save()
        s.isVisible = true
        lastVisited[name] = Date()
        notifier.clear(desk: name)
        if !s.started { checkInventory(d) }
        startOrAsk(s, d)
        w.front()
        afterDeskWindowsChanged()
    }

    /// Back to Main Window: its own window closes and it shows here again.
    func popIn(_ name: String) {
        deskWindows[name]?.window.performClose(nil)
    }

    /// The person closed a desk's window: forget it, and show the desk in
    /// the main window, where it carries on.
    func deskWindowClosed(_ name: String) {
        guard let w = deskWindows.removeValue(forKey: name) else { return }
        // Quitting leaves the windows to come back next time.
        guard !quittingNow else { return }
        ui.deskWindows[name] = nil
        ui.save()
        w.session?.container.removeFromSuperview()
        w.session?.isVisible = false
        afterDeskWindowsChanged()
        guard sessions[name] != nil, let i = deskIndex(name) else { return }
        show(i)
        window.makeKeyAndOrderFront(nil)
    }

    /// A desk stopped or went away: its window closes and is forgotten.
    func closeDeskWindow(_ name: String) {
        guard let w = deskWindows.removeValue(forKey: name) else { return }
        ui.deskWindows[name] = nil
        ui.save()
        w.closeQuietly()
        afterDeskWindowsChanged()
    }

    /// The desk was renamed: its window follows.
    func renameDeskWindow(from old: String, to new: String) {
        if let f = ui.deskWindows.removeValue(forKey: old) { ui.deskWindows[new] = f }
        guard let w = deskWindows.removeValue(forKey: old), let s = w.session else { return }
        // A window's name is fixed at creation; a new one takes its place.
        let frame = ui.deskWindows[new] ?? DeskWindow.numbers(w.window.frame)
        w.closeQuietly()
        ui.deskWindows[new] = frame
        if sessions[new] === s { popOut(new) }
    }

    /// Desks left in their own windows last time, back in them: the ones
    /// running now (held desks come straight back at launch). The others
    /// open in their window when next started.
    func restoreDeskWindows() {
        for name in ui.deskWindows.keys.sorted() {
            guard deskIndex(name) != nil else { ui.deskWindows[name] = nil; continue }
            if let s = sessions[name], s.started || s.resolving { popOut(name) }
        }
        ui.save()
    }

    /// The main window had the desk that left: the desk used last that is
    /// still in the main window, or one waiting on its Start button.
    func showAnotherInMain(except name: String) {
        let elsewhere = Set(deskWindows.keys).union([name])
        let running = sessions.filter { $0.value.started && !elsewhere.contains($0.key) }.map(\.key)
        let pick = running.max { (lastVisited[$0] ?? .distantPast) < (lastVisited[$1] ?? .distantPast) }
        if let n = pick, let i = deskIndex(n) { show(i); return }
        let others = desks.indices.filter { !desks[$0].hidden && !elsewhere.contains(desks[$0].name) }
        if let i = others.first(where: { desks[$0].name == ui.lastDesk }) ?? others.first { showWaiting(i) }
    }

    func afterDeskWindowsChanged() {
        sidebar.windowed = Set(deskWindows.keys)
        refreshRail()
        refreshTabs(sidebar.status)
    }

    /// ⌘⇧O: the desk in its own window goes back; otherwise the desk asked
    /// about (or on screen) gets one.
    @objc func toggleDeskWindow(_ sender: Any?) {
        if (sender as? NSMenuItem)?.representedObject == nil, let w = keyDeskWindow { popIn(w.name); return }
        guard let name = deskFor(sender) else { NSSound.beep(); return }
        if deskWindows[name] != nil { popIn(name) } else { popOut(name) }
    }
}
