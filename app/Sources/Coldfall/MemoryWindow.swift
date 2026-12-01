import AppKit
import ColdfallCore

/// Who is using the Mac's memory, by desk and by app, with what can be done
/// about each (see MacMemory). Opened from the Mac reading on the meter and
/// from the warning card in Needs You.
final class MemoryWindow: NSWindowController {
    /// What a button asks the controller to do.
    enum Action: Equatable { case stopStarted(String), sleep(String), endLeftovers(String), quit(String) }
    /// The name Needs You's memory card goes by.
    static let card = "Mac memory"
    struct Row {
        let owner: MacMemory.Owner
        /// "Stop What It Started" ends this much (kb); 0 hides the button.
        var startedKB: Int = 0
        var canSleep = false
        var canQuit = false
    }
    var onAction: ((Action) -> Void)?

    private let stack = NSStackView()

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 470),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Memory"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 18, right: 18)
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.documentView = doc
        w.contentView = scroll
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }

    var contentView: NSView? { window?.contentView }

    func show(stats: MacMemory.Stats?, rows: [Row], log: [String]) {
        render(stats: stats, rows: rows, log: log)
        guard let w = window else { return }
        if !w.isVisible { w.center() }
        showWindow(nil)
        w.makeKeyAndOrderFront(nil)
    }

    /// New numbers while it's open; nothing when it's closed.
    func update(stats: MacMemory.Stats?, rows: [Row], log: [String]) {
        guard window?.isVisible == true else { return }
        render(stats: stats, rows: rows, log: log)
    }

    private func render(stats: MacMemory.Stats?, rows: [Row], log: [String]) {
        let ui = Theme.ui
        // The theme, and its background drawn by the view itself, so a
        // snapshot of the view shows it too.
        if let w = window { Theme.apply(to: w) }
        if let sc = window?.contentView as? NSScrollView { sc.drawsBackground = true; sc.backgroundColor = ui.editor }
        actions = [:]
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        if let s = stats {
            let level = MacMemory.level(s)
            let head = NSTextField(labelWithString: level == .critical ? "The Mac is almost out of memory"
                                   : level == .tight ? "Memory is getting tight" : "Memory is fine")
            head.font = .systemFont(ofSize: 17, weight: .semibold)
            head.textColor = MemoryWindow.colour(level) ?? ui.text
            stack.addArrangedSubview(head)
            var facts = "\(s.freePercent)% free of \(MacMemory.gb(s.physical)) GB"
            facts += s.swapTotal > 0 ? "  ·  swap \(MacMemory.gb(s.swapUsed)) of \(MacMemory.gb(s.swapTotal)) GB" : "  ·  no swap in use"
            facts += "  ·  \(MacMemory.gb(s.compressed)) GB compressed"
            let f = NSTextField(labelWithString: facts)
            f.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            f.textColor = ui.dimText
            stack.addArrangedSubview(f)
        } else {
            stack.addArrangedSubview(label("Reading memory…", 13, ui.dimText))
        }
        for l in log.suffix(3) {
            let t = label("✓ " + l, 12, ui.text)
            stack.addArrangedSubview(t)
        }
        let desks = rows.filter { $0.owner.isDesk }
        let apps = rows.filter { !$0.owner.isDesk }.prefix(8)
        if !desks.isEmpty {
            stack.setCustomSpacing(14, after: stack.arrangedSubviews.last!)
            stack.addArrangedSubview(caps("BY DESK  (everything each desk started)"))
            for r in desks { stack.addArrangedSubview(line(r)) }
        }
        if !apps.isEmpty {
            stack.setCustomSpacing(14, after: stack.arrangedSubviews.last!)
            stack.addArrangedSubview(caps("BY APP  (all of an app's helpers added up)"))
            for r in apps { stack.addArrangedSubview(line(r)) }
        }
        stack.setCustomSpacing(14, after: stack.arrangedSubviews.last!)
        let foot = label("Stop What It Started ends the programs a desk's agent ran (an emulator, a test browser) "
                         + "and keeps the agent and its conversation. Sleep ends the desk; opening it picks the "
                         + "conversation up. Quit asks the app to quit, as ⌘Q would. Settings, Agents, can do the "
                         + "first two by itself when memory runs out.", 11.5, ui.dimText)
        foot.preferredMaxLayoutWidth = 820
        stack.addArrangedSubview(foot)
    }

    static func colour(_ l: MacMemory.Level) -> NSColor? {
        switch l {
        case .fine: return nil
        case .tight: return NSColor(srgbRed: 0.88, green: 0.55, blue: 0.20, alpha: 1)
        case .critical: return NSColor(srgbRed: 0.90, green: 0.33, blue: 0.30, alpha: 1)
        }
    }

    private func line(_ r: Row) -> NSView {
        let ui = Theme.ui, o = r.owner
        let name = label(o.name, 13, ui.text, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.widthAnchor.constraint(equalToConstant: 130).isActive = true
        var what = o.biggest.joined(separator: ", ")
        if o.processes > 1 { what += what.isEmpty ? "\(o.processes) processes" : "  ·  \(o.processes) processes" }
        if o.leftBehind { what = "left running after the desk stopped: " + what }
        let detail = label(what, 11.5, ui.dimText)
        detail.maximumNumberOfLines = 1
        detail.lineBreakMode = .byTruncatingTail
        detail.toolTip = what
        detail.widthAnchor.constraint(equalToConstant: 250).isActive = true
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let size = label(ProcessTree.label(kb: o.kb) ?? "–", 12.5, ui.text, weight: .medium, mono: true)
        size.alignment = .right
        size.widthAnchor.constraint(equalToConstant: 66).isActive = true
        let cpu = label(o.cpu >= 1 ? "\(Int(o.cpu.rounded()))% CPU" : "", 11.5, ui.dimText, mono: true)
        cpu.alignment = .right
        cpu.widthAnchor.constraint(equalToConstant: 72).isActive = true
        // The buttons in a column of their own, right-aligned, so sizes and
        // CPU line up down the list whatever each row offers.
        var buttons: [NSView] = []
        if o.leftBehind {
            buttons.append(button("End Them", .endLeftovers(o.name)))
        } else if o.isDesk {
            if let l = ProcessTree.label(kb: r.startedKB) { buttons.append(button("Stop What It Started (\(l))", .stopStarted(o.name))) }
            if r.canSleep { buttons.append(button("Sleep", .sleep(o.name))) }
        } else if r.canQuit {
            buttons.append(button("Quit", .quit(o.name)))
        }
        let actions = NSStackView(views: [NSView()] + buttons)
        actions.orientation = .horizontal
        actions.spacing = 6
        actions.widthAnchor.constraint(equalToConstant: 270).isActive = true
        let row = NSStackView(views: [name, detail, size, cpu, actions])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        row.widthAnchor.constraint(equalToConstant: 844).isActive = true
        return row
    }

    private var actions: [Int: Action] = [:]
    private func button(_ title: String, _ a: Action) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(pressed(_:)))
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11.5)
        b.tag = actions.count
        actions[b.tag] = a
        return b
    }
    @objc private func pressed(_ b: NSButton) { if let a = actions[b.tag] { onAction?(a) } }

    private func caps(_ s: String) -> NSTextField {
        let t = label(s, 10.5, Theme.ui.dimText, weight: .semibold)
        return t
    }
    private func label(_ s: String, _ size: CGFloat, _ colour: NSColor, weight: NSFont.Weight = .regular, mono: Bool = false) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        t.textColor = colour
        t.isSelectable = false
        t.maximumNumberOfLines = 3
        return t
    }
}

