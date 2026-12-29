// The reader, the files, and which columns show.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    @objc func refreshTree() { tree.refresh() }

    /// New File: named in the folder of the desk on screen (or a path inside
    /// it), made empty, and opened in the reader's editor.
    @objc func newFileInDesk() {
        let name = visible?.desk.name ?? waitingName
        guard let d = desks.first(where: { $0.name == name }), d.host == nil else { NSSound.beep(); return }
        let folder = d.resolvedCwd
        let a = NSAlert()
        a.messageText = "New file in \((folder as NSString).abbreviatingWithTildeInPath)"
        a.informativeText = "A name, or a path inside the folder (folder/name)."
        // A name from what the desks said lately: the one on screen first,
        // then the others that wrote most recently (a desk teaching you, say).
        var said: [String] = []
        if let v = visible { said.append(v.screenText(lines: 300)) }
        let others = sessions.values.filter { $0.started && $0 !== visible }
            .sorted { ($0.lastOutput ?? .distantPast) > ($1.lastOutput ?? .distantPast) }.prefix(4)
        said += others.map { $0.screenText(lines: 300) }
        let guess = ReaderEdit.suggestedName(from: said) {
            FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent($0))
        }
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        f.placeholderString = guess.map { "\($0)   (Tab to use it)" } ?? "a name, like main.py"
        let filler = TabFill(guess)
        f.delegate = filler
        a.accessoryView = f
        a.addButton(withTitle: "Create"); a.addButton(withTitle: "Cancel")
        // Laid out (buttons and all) first, or the alert gives the keys to its first button.
        a.layout()
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        _ = filler
        // Create with the box empty takes the suggestion.
        let typed = f.stringValue.trimmingCharacters(in: .whitespaces)
        let r = ReaderEdit.newFile(typed.isEmpty ? (guess ?? "") : typed, in: folder)
        guard let path = r.path else {
            let e = NSAlert(); e.messageText = "Couldn't make that file"; e.informativeText = r.problem ?? ""; e.runModal()
            return
        }
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        } catch {
            let e = NSAlert(); e.messageText = "Couldn't make that file"; e.informativeText = error.localizedDescription; e.runModal()
            return
        }
        tree.refresh()
        // Shown wherever the reader is (its pane or its own window), then edited.
        openReader(URL(fileURLWithPath: path))
        reader.openForEditing(URL(fileURLWithPath: path))
    }
    @objc func toggleHiddenFiles(_ item: NSMenuItem?) {
        ui.showHiddenFiles.toggle(); ui.save()
        FileNode.showHidden = ui.showHiddenFiles
        item?.state = ui.showHiddenFiles ? .on : .off
        tree.relistAll()
    }
    @objc func undoMove() { tree.undoLastMove() }

    // MARK: - NSSplitViewDelegate
    //
    // Floors on every pane. Without these the rail divider could be dragged —
    // or land, on a short window — such that the desk list had zero height and
    // no way back, which is exactly what happened with the tree on top.

    func splitView(_ sv: NSSplitView, constrainMinCoordinate p: CGFloat,
                   ofSubviewAt i: Int) -> CGFloat {
        if sv === rail { return p + 80 }
        // rail at least 170; the terminal at least 320.
        if sv === split { return p + (i == 0 ? 170 : 320) }
        return p + 120          // a pane, which needs far less room than the rail
    }

    func splitView(_ sv: NSSplitView, constrainMaxCoordinate p: CGFloat,
                   ofSubviewAt i: Int) -> CGFloat {
        if sv === rail { return p - 120 }
        // terminal at least 320; the reader at least 280.
        if sv === split { return p - (i == 0 ? 320 : 280) }
        return p - 120
    }

    func splitView(_ sv: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        // Only the terminal absorbs a window resize; the rail and the reader
        // keep the widths the user gave them. Panes inside a desk share.
        sv === split ? view === center : true
    }

    /// Pin a view to every edge of a container.
    func mount(_ v: NSView, in box: NSView) {
        v.removeFromSuperview()
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: box.topAnchor),
            v.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
    }

    private func ensureReaderWindow() {
        guard readerWindow == nil else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 900),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentView = readerWindowBox
        w.title = "Files"
        Theme.apply(to: w)
        w.isReleasedWhenClosed = false
        w.delegate = self
        if let main = window {
            w.setFrameOrigin(NSPoint(x: main.frame.maxX + 12, y: main.frame.origin.y))
        }
        readerWindow = w
    }

    /// Put the reader back in the pane beside the terminal.
    func dockReader(show: Bool) {
        reader.poppedOut = false
        readerWindow?.orderOut(nil)       // orderOut, not close: close would re-enter here
        ui.readerPoppedOut = false
        // Asked for, it takes the column back from Activity. Its window merely
        // closed, Activity stays where it is.
        if show { ui.activityShown = false }
        ui.readerHidden = !show
        ui.save()
        applyRightPane()
    }

    /// Move the reader into its own window — for a second screen.
    func popOutReader() {
        ensureReaderWindow()
        mount(reader, in: readerWindowBox)
        reader.poppedOut = true
        ui.readerPoppedOut = true
        // The pane collapses (unless Activity is in it), but the user's hidden/shown preference is left
        // alone so docking back restores it.
        ui.save()
        applyRightPane()
        readerWindow?.makeKeyAndOrderFront(nil)
    }

    /// Closing the popped-out window docks the reader back rather than
    /// throwing its tabs away. It comes back hidden: closing meant "out of the
    /// way", and cmd-opt-B shows it again.
    func windowWillClose(_ n: Notification) {
        guard (n.object as? NSWindow) === readerWindow, reader.poppedOut else { return }
        DispatchQueue.main.async { self.dockReader(show: false) }
    }

    func openReader(_ url: URL, line: Int? = nil, front: Bool = true) {
        // Opening a file means the reader, not Activity.
        if ui.activityShown { ui.activityShown = false; ui.save(); applyRightPane() }
        reader.open(url, line: line)
        if reader.poppedOut {
            ensureReaderWindow()
            if front { readerWindow?.makeKeyAndOrderFront(nil) } else { readerWindow?.orderFront(nil) }
        } else if readerPane.isHidden {
            setReaderPaneHidden(false)    // opening a file on purpose shows the reader
        }
    }

    /// Files from Finder, `open` or `coldfall-cli show`: in the reader, with
    /// the keys left where they are.
    func application(_ app: NSApplication, open urls: [URL]) {
        // Opened by the file itself: kept until there's a window.
        guard launchedWindow else { openAtLaunch += urls; return }
        showQuietly(urls)
    }

    func showQuietly(_ urls: [URL]) {
        for u in urls.suffix(10) where u.isFileURL && ShowFile.problem(u.path) == nil {
            let keys = window.firstResponder
            openReader(u, front: false)
            if let keys, window.firstResponder !== keys { window.makeFirstResponder(keys) }
        }
    }

    // MARK: - layout toggles: cmd-B, cmd-opt-B, cmd-J — VS Code's keys

    @objc func toggleRail() {
        rail.isHidden.toggle()
        ui.railHidden = rail.isHidden
        ui.save()
        split.adjustSubviews()
        split.needsDisplay = true
        refreshToggles()
    }

    @objc func toggleReader() {
        if reader.poppedOut { dockReader(show: true); return }
        // With Activity in the column, the reader isn't showing: show it.
        if ui.activityShown { ui.activityShown = false; setReaderPaneHidden(false); return }
        setReaderPaneHidden(!ui.readerHidden)
    }

    func setReaderPaneHidden(_ h: Bool) {
        ui.readerHidden = h
        ui.save()
        applyRightPane()
    }

    /// Put the reader pane in the split, or take it out.
    ///
    /// Hiding it in place was not enough: the split view kept drawing the
    /// divider for the hidden pane where it used to be, a dark line down the
    /// middle of the terminal. Out of the split, there is no divider to draw.
    func placeReaderPane(shown: Bool) {
        readerPane.isHidden = !shown
        let inSplit = readerPane.superview === split
        if !shown, inSplit {
            if readerPane.frame.width > 0 { readerWidth = readerPane.frame.width }
            split.removeArrangedSubview(readerPane)
            readerPane.removeFromSuperview()
            split.adjustSubviews()
        } else if shown, !inSplit {
            split.addArrangedSubview(readerPane)
            split.adjustSubviews()
            let w = split.bounds.width
            let want = readerWidth > 0 ? readerWidth : max(300, min(520, w * 0.34))
            split.setPosition(w - want, ofDividerAt: 1)
        } else {
            split.adjustSubviews()
        }
        split.needsDisplay = true
    }

    @objc func toggleMeter() {
        let h = !meter.isHidden
        meter.isHidden = h
        meterZero.isActive = h
        ui.meterHidden = h
        ui.save()
        refreshToggles()
    }

    @objc func popOutOrDock() {
        if reader.poppedOut { dockReader(show: true) } else { popOutReader() }
    }

    func refreshToggles() {
        strip.setShowing(rail: !rail.isHidden,
                         reader: reader.poppedOut || (!readerPane.isHidden && !ui.activityShown),
                         meter: !meter.isHidden)
    }

    /// Restore the layout the user left, from ui.json.
    func applySavedLayout() {
        rail.isHidden = ui.railHidden
        meter.isHidden = ui.meterHidden
        meterZero.isActive = ui.meterHidden
        if ui.readerPoppedOut, !ui.simple { popOutReader() } else { applyRightPane() }
        applySimple()
        split.adjustSubviews()
        refreshToggles()
    }

    /// The simple window: the desk list and the desk, nothing else. The
    /// tabs, the explorer, the reader, the meter and the layout buttons go;
    /// your own settings for each are kept for when you switch back.
    func applySimple() {
        let s = ui.simple
        sidebar.simple = s
        rail.isHidden = s ? false : ui.railHidden
        applyRailOrder()
        tabs.isHidden = s
        deskUnderTabs.isActive = !s
        deskAtTop.isActive = s
        meter.isHidden = s || ui.meterHidden
        meterZero.isActive = s || ui.meterHidden
        strip.setSimple(s)
        simpleItem?.state = s ? .on : .off
    }

    @objc func toggleSimple() {
        ui.simple.toggle(); ui.save()
        toggleSimpleApplied()
    }

    /// Lay the window out for `ui.simple` as it now stands.
    func toggleSimpleApplied() {
        applyRightPane()
        applySimple()
        split.adjustSubviews()
        refreshToggles()
        fitRail()
    }
}
