import AppKit
import ColdfallCore
import PDFKit

/// A viewer with tabs, and a small editor for changes by hand (Edit; see
/// ReaderEdit in the core). Open in Editor hands a file to a real one.
///
/// Two ways a file lands here. You click it in the tree, or an agent writes it
/// and the workspace watcher opens it for you — which is the behaviour worth
/// having: you do not know which file the agent is about to touch, so you
/// cannot have opened it first.
///
/// Agent-opened tabs are marked as transient (italic, like a preview tab) and
/// the oldest is recycled, so a busy agent does not bury you in tabs. Clicking
/// one, or editing what it shows, makes it permanent.
final class ReaderView: NSView {
    private let tabBar = NSStackView()
    private let tabScroll = NSScrollView()
    private let container = NSView()
    private let titleBar = NSTextField(labelWithString: "")
    /// Moves the reader between its pane and its own window.
    private let popBtn = NSButton()
    var onPopToggle: (() -> Void)?
    /// In its own window rather than the pane. Flips the button's icon.
    var poppedOut = false { didSet { updatePopButton() } }

    private struct Tab {
        let url: URL
        var view: NSView
        var transient: Bool
        var watcher: DispatchSourceFileSystemObject?
        /// Being edited: what the file held when editing started, and the editor.
        var edit: Editing?
    }
    final class Editing {
        var base: Data
        let tv: NSTextView
        /// A desk (or anything) changed the file on disk since editing started.
        var diskChanged = false
        init(base: Data, tv: NSTextView) { self.base = base; self.tv = tv }
        var dirty: Bool { ReaderEdit.dirty(base: base, mine: tv.string) }
    }
    /// Edit, Save, Done, Open in Editor: beside the pop-out button.
    private let editBtn = NSButton(), saveBtn = NSButton(), doneBtn = NSButton(), openBtn = NSButton()
    private let tools = NSStackView()
    private var tabs: [Tab] = []
    private var activeIndex: Int? = nil
    private let maxTransient = 4

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.ui.editor.cgColor

        tabBar.orientation = .horizontal
        tabBar.spacing = 4
        tabBar.alignment = .centerY
        // gravityAreas packs left. The default distribution spreads slack
        // between items, so bolding the active tab shoved the others right.
        tabBar.distribution = .gravityAreas
        tabBar.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        tabScroll.documentView = tabBar
        tabScroll.hasHorizontalScroller = false
        tabScroll.drawsBackground = false
        tabScroll.translatesAutoresizingMaskIntoConstraints = false

        titleBar.font = .systemFont(ofSize: 12)
        titleBar.textColor = .secondaryLabelColor
        titleBar.lineBreakMode = .byTruncatingHead
        titleBar.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false

        popBtn.imagePosition = .imageOnly
        popBtn.isBordered = false
        popBtn.bezelStyle = .inline
        popBtn.target = self
        popBtn.action = #selector(popToggled)
        popBtn.translatesAutoresizingMaskIntoConstraints = false
        updatePopButton()

        let specs: [(NSButton, String, String, String, Selector)] = [
            (editBtn, "Edit", "pencil", "Edit this file here. ⌘S saves; Done goes back to reading.", #selector(editPressed)),
            (saveBtn, "Save", "square.and.arrow.down", "Save (⌘S)", #selector(savePressed)),
            (doneBtn, "Done", "checkmark", "Back to reading. Asks first if there are changes not saved.", #selector(donePressed)),
            (openBtn, "Open in Editor", "chevron.left.forwardslash.chevron.right", "Open this file in your code editor", #selector(openInEditor)),
        ]
        for (b, title, sym, tip, sel) in specs {
            b.title = title
            b.image = NSImage(systemSymbolName: sym, accessibilityDescription: title)
            b.imagePosition = b === openBtn ? .imageOnly : .imageLeading
            b.bezelStyle = .inline
            b.isBordered = false
            b.font = .systemFont(ofSize: 11.5)
            b.contentTintColor = Theme.ui.dimText
            b.toolTip = tip
            b.target = self
            b.action = sel
        }
        saveBtn.keyEquivalent = "s"
        saveBtn.keyEquivalentModifierMask = [.command]
        tools.setViews([editBtn, saveBtn, doneBtn, openBtn], in: .leading)
        tools.orientation = .horizontal
        tools.spacing = 6
        tools.translatesAutoresizingMaskIntoConstraints = false
        tools.setHuggingPriority(.required, for: .horizontal)

        addSubview(tabScroll); addSubview(tools); addSubview(popBtn); addSubview(titleBar); addSubview(container)
        NSLayoutConstraint.activate([
            popBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            popBtn.centerYAnchor.constraint(equalTo: tabScroll.centerYAnchor),
            popBtn.widthAnchor.constraint(equalToConstant: 24),
            popBtn.heightAnchor.constraint(equalToConstant: 20),
            tabScroll.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            tabScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: popBtn.leadingAnchor, constant: -4),
            tools.centerYAnchor.constraint(equalTo: tabScroll.centerYAnchor),
            tabScroll.trailingAnchor.constraint(equalTo: tools.leadingAnchor, constant: -4),
            tabScroll.heightAnchor.constraint(equalToConstant: 30),
            titleBar.topAnchor.constraint(equalTo: tabScroll.bottomAnchor, constant: 2),
            titleBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            container.topAnchor.constraint(equalTo: titleBar.bottomAnchor, constant: 4),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        showPlaceholder()
        updateTools()
    }
    required init?(coder: NSCoder) { fatalError() }
    convenience init() { self.init(frame: .zero) }

    @objc private func popToggled() { onPopToggle?() }

    private func updatePopButton() {
        let (sym, tip) = poppedOut
            ? ("arrow.down.left.square", "Put the reader back beside the terminal")
            : ("arrow.up.forward.square", "Open the reader in its own window — for a second screen")
        popBtn.image = NSImage(systemSymbolName: sym, accessibilityDescription: tip)
        popBtn.toolTip = tip
        popBtn.contentTintColor = Theme.ui.dimText
    }

    /// Repaint in the theme now in force: the window around the file, and every
    /// open file in place, so scroll position, selection and changes not saved
    /// stay as they are.
    func restyle() {
        layer?.backgroundColor = Theme.ui.editor.cgColor
        updatePopButton()
        for b in [editBtn, saveBtn, doneBtn, openBtn] { b.contentTintColor = Theme.ui.dimText }
        let font = Theme.current().font.withSize(13)
        for t in tabs {
            if let md = t.view as? MarkdownView { md.restyle(); continue }
            guard let tv = (t.view as? NSScrollView)?.documentView as? NSTextView else { continue }
            let ext = t.url.pathExtension.lowercased()
            if tv.isEditable { tv.typingAttributes[.foregroundColor] = Theme.ui.text; tv.typingAttributes[.font] = font }
            if let hl = Highlight.attributed(tv.string, ext: ext, font: font) {
                // Its colours follow light and dark by themselves; a new font doesn't.
                if tv.font?.fontName != font.fontName { recolour(tv, with: hl) }
            } else {
                tv.font = font
                tv.textColor = Theme.ui.text
            }
        }
        // A tab's fill is fixed when it's drawn, so draw them again, in the new appearance.
        effectiveAppearance.performAsCurrentDrawingAppearance { rebuildTabs() }
        updateTools()
    }

    /// Attributes only, never the text, so undo and the cursor are untouched.
    private func recolour(_ tv: NSTextView, with hl: NSAttributedString) {
        guard let storage = tv.textStorage, hl.length == storage.length else { return }
        storage.beginEditing()
        hl.enumerateAttributes(in: NSRange(location: 0, length: hl.length)) { attrs, r, _ in
            storage.setAttributes(attrs, range: r)
        }
        storage.endEditing()
    }

    // MARK: - opening

    /// Clicked in the tree: a permanent tab.
    func open(_ url: URL) { openTab(url, transient: false) }

    /// ⌘-clicked in a desk's terminal: a permanent tab, at that line if one was given.
    func open(_ url: URL, line: Int?) {
        open(url)
        guard let line, let i = activeIndex, ShowFile.same(tabs[i].url, url),
              let tv = (tabs[i].view as? NSScrollView)?.documentView as? NSTextView else { return }
        let text = tv.string as NSString
        var start = 0, n = 1
        while n < line {
            let r = text.range(of: "\n", range: NSRange(location: start, length: text.length - start))
            guard r.location != NSNotFound else { break }
            start = r.location + 1; n += 1
        }
        let range = text.lineRange(for: NSRange(location: min(start, text.length), length: 0))
        // After layout, or it scrolls a text view that has no size yet.
        DispatchQueue.main.async {
            tv.scrollRangeToVisible(range)
            tv.setSelectedRange(range)
            tv.showFindIndicator(for: range)
        }
    }

    /// Written by an agent: a transient tab, recycled once there are too many.
    func openFromAgent(_ url: URL) { openTab(url, transient: true) }

    private func openTab(_ url: URL, transient: Bool) {
        if let i = tabs.firstIndex(where: { ShowFile.same($0.url, url) }) {
            if !transient { tabs[i].transient = false }   // clicking pins it
            select(i)
            return
        }
        guard let v = buildView(for: url, transient: transient) else { return }

        if transient {
            // Keep the flood bounded: recycle the oldest transient tab.
            let transients = tabs.enumerated().filter { $0.element.transient && $0.element.edit == nil }
            if transients.count >= maxTransient, let oldest = transients.first {
                close(at: oldest.offset, rebuild: false)
            }
        }
        var t = Tab(url: url, view: v, transient: transient, watcher: nil)
        t.watcher = watch(url)
        tabs.append(t)
        select(tabs.count - 1)
    }

    private func select(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        activeIndex = i
        container.subviews.forEach { $0.removeFromSuperview() }
        let v = tabs[i].view
        v.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: container.topAnchor),
            v.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        updateTitle()
        rebuildTabs()
        updateTools()
        if let e = tabs[i].edit { window?.makeFirstResponder(e.tv) }
    }

    private func close(at i: Int, rebuild: Bool = true) {
        guard tabs.indices.contains(i) else { return }
        if let e = tabs[i].edit, e.dirty, !askToSave(i) { return }
        tabs[i].watcher?.cancel()
        tabs.remove(at: i)
        if tabs.isEmpty { activeIndex = nil; showPlaceholder(); if rebuild { rebuildTabs() }; updateTools(); return }
        select(min(i, tabs.count - 1))
    }

    @objc private func tabClicked(_ s: NSButton) { select(s.tag) }
    @objc private func tabClosed(_ s: NSButton) { close(at: s.tag) }

    private func rebuildTabs() {
        tabBar.arrangedSubviews.forEach { tabBar.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (i, t) in tabs.enumerated() {
            tabBar.addArrangedSubview(chip(index: i, tab: t, active: i == activeIndex))
        }
        // Absorb the slack so tabs stay packed to the left.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        tabBar.addArrangedSubview(spacer)

        tabBar.layoutSubtreeIfNeeded()
        tabBar.frame = NSRect(x: 0, y: 0,
                              width: max(tabBar.fittingSize.width, tabScroll.bounds.width),
                              height: 30)
        // The one you're reading is never cut off at the edge.
        if let i = activeIndex, tabBar.arrangedSubviews.indices.contains(i) {
            tabBar.layoutSubtreeIfNeeded()
            tabBar.scrollToVisible(tabBar.arrangedSubviews[i].frame.insetBy(dx: -8, dy: 0))
        }
    }

    /// A tab needs to look like a tab. The first build was bare text on the
    /// window background and was genuinely hard to see.
    private func chip(index i: Int, tab t: Tab, active: Bool) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 5
        box.layer?.backgroundColor = active
            ? NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
            : NSColor.quaternaryLabelColor.withAlphaComponent(0.5).cgColor
        box.layer?.borderWidth = active ? 1 : 0
        box.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor

        // A dot before the name while it has changes not saved.
        let label = NSButton(title: (t.edit?.dirty == true ? "● " : "") + t.url.lastPathComponent, target: self, action: #selector(tabClicked(_:)))
        label.tag = i
        label.bezelStyle = .inline
        label.isBordered = false
        let base = NSFont.systemFont(ofSize: 11.5, weight: active ? .semibold : .regular)
        label.font = t.transient
            ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
            : base
        label.contentTintColor = active ? .controlAccentColor : .labelColor
        label.toolTip = t.transient
            ? "\(t.url.path)\n\nOpened by a desk. Click to keep it."
            : t.url.path

        let x = NSButton(title: "×", target: self, action: #selector(tabClosed(_:)))
        x.tag = i; x.bezelStyle = .inline; x.isBordered = false
        x.font = .systemFont(ofSize: 12)
        x.contentTintColor = .tertiaryLabelColor

        let row = NSStackView(views: [label, x])
        row.orientation = .horizontal
        row.spacing = 1
        row.edgeInsets = NSEdgeInsets(top: 3, left: 9, bottom: 3, right: 5)
        row.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: box.topAnchor),
            row.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
        box.setContentHuggingPriority(.required, for: .horizontal)
        return box
    }

    // MARK: - content

    private func swapPlaceholder(_ v: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        v.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(v)
        NSLayoutConstraint.activate([
            v.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            v.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
    }

    private func showPlaceholder() {
        let l = NSTextField(labelWithString: "Pick a file, or let a desk open one.")
        l.textColor = .secondaryLabelColor
        swapPlaceholder(l)
        titleBar.stringValue = ""
    }

    private func message(_ s: String) -> NSView {
        let l = NSTextField(labelWithString: s)
        l.textColor = .tertiaryLabelColor
        l.alignment = .center
        return l
    }

    /// `transient`: opened because a desk wrote it. Then a file with lines
    /// too long to show in full isn't opened at all (see ReaderText).
    private func buildView(for url: URL, transient: Bool = false) -> NSView? {
        let ext = url.pathExtension.lowercased()

        if ext == "pdf", let doc = PDFDocument(url: url) {
            let v = PDFView(); v.document = doc; v.autoScales = true
            v.displayMode = .singlePageContinuous
            return v
        }
        if ["png","jpg","jpeg","gif","heic","webp","tiff","bmp","svg"].contains(ext),
           let img = NSImage(contentsOf: url) {
            let v = NSImageView(); v.image = img
            v.imageScaling = .scaleProportionallyUpOrDown
            return v
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return message("Could not read that file.")
        }
        if data.prefix(8000).contains(0) { return message("Binary file — nothing to show.") }
        // Lines cut and size capped, so no file can hold the window while
        // it's laid out (a 1 MB one-line JSON file did, for over a minute).
        guard let prepared = ReaderText.prepare(data) else {
            return message("Could not decode that file as text.")
        }
        if transient, prepared.cutLines > 0 { return nil }
        let text = prepared.note.map { "[\($0)]\n\n" } .map { $0 + prepared.text } ?? prepared.text

        // Markdown is prose meant to be rendered, and most of what agents
        // write is markdown. Showing its raw source in a terminal font — `#`
        // before headings, tables as rows of pipes — was the "looks like
        // dogshit" report. Render it instead.
        if ["md", "markdown", "mdown", "mkd"].contains(ext) {
            let v = MarkdownView(markdown: text, fileURL: url)
            v.onOpenFile = { [weak self] u in self?.open(u) }
            return v
        }

        let tv = NSTextView()
        tv.isEditable = false
        tv.drawsBackground = false
        // 13 rather than 12, and the theme's text colour set explicitly.
        // Nothing set a colour before, so plain text inherited a washed-out
        // grey that was hard to read against the dark editor background.
        let f = Theme.current().font.withSize(13)
        tv.font = f
        tv.textColor = Theme.ui.text
        tv.textContainerInset = NSSize(width: 18, height: 14)
        let para = NSMutableParagraphStyle(); para.lineSpacing = 3
        tv.defaultParagraphStyle = para
        if let hl = Highlight.attributed(text, ext: ext, font: f) {
            tv.isRichText = true
            tv.textStorage?.setAttributedString(hl)
        } else {
            tv.isRichText = false
            tv.string = text
            tv.textColor = Theme.ui.text
        }
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    /// Agents rewrite files while you are reading them, so each tab watches its
    /// own file and refreshes in place, keeping scroll position.
    private var pendingRefresh = Set<URL>()

    private func watch(_ url: URL) -> DispatchSourceFileSystemObject? {
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            // One refresh per burst of writes, not one per write: each rebuilds
            // and re-highlights up to 2MB on the main thread.
            guard let self, self.pendingRefresh.insert(url).inserted else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.pendingRefresh.remove(url)
                self?.refresh(url)
            }
        }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        return src
    }

    private func refresh(_ url: URL) {
        guard let i = tabs.firstIndex(where: { $0.url == url }) else { return }
        // Being edited: never rebuilt under you. A change on disk is noted
        // (not our own save, which leaves it matching), and saving will ask.
        if let e = tabs[i].edit {
            tabs[i].watcher?.cancel()
            tabs[i].watcher = watch(url)
            let disk = try? Data(contentsOf: url)
            e.diskChanged = disk != e.base
            if activeIndex == i { updateTitle() }
            return
        }
        // A rendered page reloads itself in place, keeping the reader's
        // scroll position — rebuilding the view would flicker and jump to top.
        // One that has grown past what opening it would show is opened again.
        if let md = tabs[i].view as? MarkdownView,
           (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 <= ReaderText.maxBytes,
           let text = try? String(contentsOf: url, encoding: .utf8) {
            md.reload(markdown: text)
            tabs[i].watcher?.cancel()
            tabs[i].watcher = watch(url)
            return
        }
        guard let fresh = buildView(for: url) else { return }
        let offset = (tabs[i].view as? NSScrollView)?.contentView.bounds.origin
        tabs[i].view = fresh
        // Replacing by path rather than trusting the descriptor: agents replace
        // files at least as often as they write in place.
        tabs[i].watcher?.cancel()
        tabs[i].watcher = watch(url)
        if activeIndex == i {
            select(i)
            if let o = offset, let sv = tabs[i].view as? NSScrollView {
                sv.contentView.scroll(to: o); sv.reflectScrolledClipView(sv.contentView)
            }
        }
    }

    // MARK: - editing (see ReaderEdit)

    private var active: Tab? { activeIndex.flatMap { tabs.indices.contains($0) ? tabs[$0] : nil } }

    private func updateTitle() {
        guard let t = active else { titleBar.stringValue = ""; return }
        let path = (t.url.path as NSString).abbreviatingWithTildeInPath
        guard let e = t.edit else { titleBar.stringValue = path; titleBar.textColor = .secondaryLabelColor; return }
        titleBar.stringValue = "Editing " + path + (e.diskChanged ? "  ·  changed on disk since you started" : "")
        titleBar.textColor = e.diskChanged ? .systemOrange : .secondaryLabelColor
    }

    private func updateTools() {
        let t = active
        let media = t.map { ["pdf", "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp", "svg"].contains($0.url.pathExtension.lowercased()) } ?? true
        let editing = t?.edit != nil
        editBtn.isHidden = t == nil || media || editing
        saveBtn.isHidden = !editing
        doneBtn.isHidden = !editing
        openBtn.isHidden = t == nil
        saveBtn.isEnabled = t?.edit?.dirty ?? false
        saveBtn.contentTintColor = saveBtn.isEnabled ? .controlAccentColor : Theme.ui.dimText
    }

    /// Any tab with changes not saved.
    var hasUnsavedEdits: Bool { tabs.contains { $0.edit?.dirty == true } }

    /// Before quitting: each tab with changes not saved, asked about.
    /// False if one was cancelled.
    func settleEdits() -> Bool {
        for i in tabs.indices where tabs[i].edit?.dirty == true {
            select(i)
            if !askToSave(i) { return false }
        }
        return true
    }

    /// `--reader-edit` (with --snapshot): the open tab in its editor, with a change.
    func editForPicture() {
        editPressed()
        if let i = activeIndex, let e = tabs[i].edit { e.tv.insertText("# edited here\n", replacementRange: NSRange(location: 0, length: 0)); rebuildTabs(); updateTools() }
    }

    /// A new file, made empty a moment ago: open it to write in.
    func openForEditing(_ url: URL) {
        open(url)
        if let i = activeIndex, tabs[i].url == url, tabs[i].edit == nil { editPressed() }
    }

    @objc private func editPressed() {
        guard let i = activeIndex else { return }
        let url = tabs[i].url
        guard let data = try? Data(contentsOf: url) else { NSSound.beep(); return }
        if let why = ReaderEdit.refusal(data) {
            let a = NSAlert()
            a.messageText = "Can't edit \(url.lastPathComponent) here"
            a.informativeText = why + " Open it in your code editor instead."
            a.addButton(withTitle: "Open in Editor"); a.addButton(withTitle: "Cancel")
            if a.runModal() == .alertFirstButtonReturn { openInEditor() }
            return
        }
        let text = String(decoding: data, as: UTF8.self)
        let tv = NSTextView()
        tv.isEditable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        // Code, not prose: nothing rewrites what you type.
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = false
        let f = Theme.current().font.withSize(13)
        tv.font = f
        tv.textColor = Theme.ui.text
        tv.insertionPointColor = .controlAccentColor
        tv.textContainerInset = NSSize(width: 18, height: 14)
        let para = NSMutableParagraphStyle(); para.lineSpacing = 3
        tv.defaultParagraphStyle = para
        tv.typingAttributes = [.font: f, .foregroundColor: Theme.ui.text, .paragraphStyle: para]
        tv.string = text
        if let hl = Highlight.attributed(text, ext: url.pathExtension.lowercased(), font: f) {
            tv.textStorage?.setAttributedString(hl)
        }
        // No wrapping while editing: a wrapped line starts at the left edge
        // and reads as wrong indentation, which matters in Python.
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.autoresizingMask = [.width]
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        // Where you were reading is where you start editing.
        let offset = (tabs[i].view as? NSScrollView)?.contentView.bounds.origin
        tabs[i].view = scroll
        tabs[i].transient = false
        tabs[i].edit = Editing(base: data, tv: tv)
        select(i)
        if let o = offset { scroll.contentView.scroll(to: o); scroll.reflectScrolledClipView(scroll.contentView) }
        tv.setSelectedRange(NSRange(location: 0, length: 0))
    }

    @objc private func savePressed() {
        guard let i = activeIndex, tabs[i].edit != nil else { return }
        _ = save(i)
    }

    /// Save tab `i`. False if it wasn't saved (cancelled or failed).
    private func save(_ i: Int) -> Bool {
        guard let e = tabs[i].edit else { return true }
        let url = tabs[i].url
        let disk = try? Data(contentsOf: url)
        switch ReaderEdit.save(base: e.base, disk: disk, mine: e.tv.string) {
        case .unchanged:
            e.base = disk ?? e.base; e.diskChanged = false
        case .write(let bytes):
            guard write(bytes, to: url) else { return false }
            e.base = bytes; e.diskChanged = false
        case .gone, .changedOnDisk:
            let gone = disk == nil
            let a = NSAlert()
            a.messageText = gone ? "\(url.lastPathComponent) was deleted while you edited it"
                                 : "\(url.lastPathComponent) changed on disk while you edited it"
            a.informativeText = gone ? "Save puts your version back."
                : "A desk (or something else) wrote to it since you started. Keep Mine replaces their change with yours; "
                + "Take Theirs drops your changes and shows the file as it is now."
            // Compare first, so Return looks before anything is replaced.
            if gone { a.addButton(withTitle: "Save") }
            else { a.addButton(withTitle: "Compare…"); a.addButton(withTitle: "Keep Mine"); a.addButton(withTitle: "Take Theirs") }
            a.addButton(withTitle: "Cancel")
            let r = a.runModal()
            let keepMine = gone ? r == .alertFirstButtonReturn : r == .alertSecondButtonReturn
            if !gone, r == .alertFirstButtonReturn, let disk {
                compare(theirs: disk, mine: e.tv.string, name: url.lastPathComponent)
                return save(i)
            } else if keepMine {
                let bytes = Data(e.tv.string.utf8)
                guard write(bytes, to: url) else { return false }
                e.base = bytes; e.diskChanged = false
            } else if !gone, r == .alertThirdButtonReturn, let disk {
                e.base = disk; e.diskChanged = false
                e.tv.string = String(decoding: disk, as: UTF8.self)
                if let hl = Highlight.attributed(e.tv.string, ext: url.pathExtension.lowercased(), font: e.tv.font ?? .systemFont(ofSize: 13)) {
                    e.tv.textStorage?.setAttributedString(hl)
                }
            } else {
                return false
            }
        }
        updateTitle(); rebuildTabs(); updateTools()
        return true
    }

    private func write(_ bytes: Data, to url: URL) -> Bool {
        do { try bytes.write(to: url, options: .atomic); return true } catch {
            let a = NSAlert(); a.messageText = "Couldn't save \(url.lastPathComponent)"
            a.informativeText = error.localizedDescription; a.runModal()
            return false
        }
    }

    /// What changed between their version on disk and yours, as diff shows it.
    private func compare(theirs: Data, mine: String, name: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coldfall-compare-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("on disk"), b = dir.appendingPathComponent("yours")
        try? theirs.write(to: a); try? Data(mine.utf8).write(to: b)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
        p.arguments = ["-u", "--label", "\(name) on disk", "--label", "\(name) yours", a.path, b.path]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try? p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile().prefix(200_000), as: UTF8.self)
        p.waitUntilExit()
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 380))
        tv.isEditable = false
        tv.font = Theme.current().font.withSize(11.5)
        tv.string = text.isEmpty ? "No difference." : text
        let sv = NSScrollView(frame: tv.frame)
        sv.documentView = tv; sv.hasVerticalScroller = true; sv.hasHorizontalScroller = true
        let al = NSAlert()
        al.messageText = "\(name): on disk (−) and yours (+)"
        al.accessoryView = sv
        // Return closes it: the text can be selected but never takes the keys first.
        al.window.initialFirstResponder = al.buttons.first
        al.runModal()
    }

    @objc private func donePressed() {
        guard let i = activeIndex else { return }
        if tabs[i].edit?.dirty == true, !askToSave(i) { return }
        endEditing(i)
    }

    /// Back to reading: the view rebuilt from the file as it is now.
    private func endEditing(_ i: Int) {
        guard tabs.indices.contains(i), tabs[i].edit != nil else { return }
        tabs[i].edit = nil
        if let v = buildView(for: tabs[i].url) { tabs[i].view = v }
        if activeIndex == i { select(i) } else { rebuildTabs() }
    }

    /// Changes not saved in tab `i`: Save, Don't Save or Cancel. True to go on.
    private func askToSave(_ i: Int) -> Bool {
        let a = NSAlert()
        a.messageText = "Save your changes to \(tabs[i].url.lastPathComponent)?"
        a.informativeText = "If you don't, they're lost."
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Don't Save"); a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: return save(i)
        case .alertSecondButtonReturn:
            if let e = tabs[i].edit { e.tv.string = String(decoding: e.base, as: UTF8.self) }
            return true
        default: return false
        }
    }

    /// Open in Editor: VS Code, Cursor, Zed and the like, never the file's
    /// default app (for a .py file, Python Launcher, which runs it).
    @objc private func openInEditor() {
        guard let t = active else { return }
        let ws = NSWorkspace.shared
        guard let ed = ReaderEdit.editor(installed: { ws.urlForApplication(withBundleIdentifier: $0) != nil }),
              let app = ws.urlForApplication(withBundleIdentifier: ed.id) else { NSSound.beep(); return }
        if t.edit?.dirty == true, let i = activeIndex {
            let a = NSAlert()
            a.messageText = "Save your changes first?"
            a.informativeText = "\(ed.name) opens the file as it is on disk."
            a.addButton(withTitle: "Save and Open"); a.addButton(withTitle: "Open Without Saving"); a.addButton(withTitle: "Cancel")
            let r = a.runModal()
            if r == .alertThirdButtonReturn { return }
            if r == .alertFirstButtonReturn, !save(i) { return }
        }
        ws.open([t.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

extension ReaderView: NSTextViewDelegate {
    /// Typing: the dot on the tab and the Save button follow whether there
    /// are changes, checked a moment after the last key rather than on every one.
    func textDidChange(_ n: Notification) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(editsChanged), object: nil)
        perform(#selector(editsChanged), with: nil, afterDelay: 0.25)
    }
    @objc fileprivate func editsChanged() {
        rebuildTabs(); updateTools()
        // The colours follow what's typed.
        guard let i = activeIndex, let e = tabs[i].edit, let storage = e.tv.textStorage,
              storage.length < 300_000, let f = e.tv.font,
              let hl = Highlight.attributed(e.tv.string, ext: tabs[i].url.pathExtension.lowercased(), font: f),
              hl.length == storage.length else { return }
        recolour(e.tv, with: hl)
        e.tv.typingAttributes = [.font: f, .foregroundColor: Theme.ui.text]
    }

    /// Return keeps the line's indentation (one step more after a `:` or an
    /// open bracket); Tab inserts the file's own indent, four spaces unless it
    /// uses tabs. What's pasted goes in exactly as copied.
    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard let i = activeIndex, tabs[i].edit?.tv === tv else { return false }
        let ns = tv.string as NSString
        let at = tv.selectedRange()
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            let lineStart = ns.lineRange(for: NSRange(location: at.location, length: 0)).location
            let before = ns.substring(with: NSRange(location: lineStart, length: at.location - lineStart))
            tv.insertText("\n" + ReaderEdit.newlineIndent(after: before, unit: ReaderEdit.indentUnit(tv.string)), replacementRange: at)
            return true
        case #selector(NSResponder.insertTab(_:)):
            tv.insertText(ReaderEdit.indentUnit(tv.string), replacementRange: at)
            return true
        default:
            return false
        }
    }
}
