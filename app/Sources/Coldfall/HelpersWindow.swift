import AppKit
import ColdfallCore

/// A desk's helper agents, live: each one's kind, task and state on the
/// left, and everything the chosen one has done on the right (see Helpers
/// in the core). Opened from the "helpers working" button on the pane.
final class HelpersWindow: NSWindowController, NSWindowDelegate {
    let desk: String
    var onClose: (() -> Void)?
    private var helpers: [Helpers.Helper] = []
    private var selected: String?
    private let list = NSStackView()
    private let steps = NSTextView()
    private let stepsScroll = NSScrollView()
    private let heading = NSTextField(labelWithString: "")
    private let empty = NSTextField(wrappingLabelWithString: "")
    private var shownSteps: (id: String, total: Int)?

    init(desk: String) {
        self.desk = desk
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 500),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "\(desk): helpers"
        w.minSize = NSSize(width: 560, height: 300)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        build()
    }
    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { onClose?() }

    private func build() {
        guard let v = window?.contentView else { return }
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 8
        list.translatesAutoresizingMaskIntoConstraints = false
        let flip = FlippedView()
        flip.translatesAutoresizingMaskIntoConstraints = false
        flip.addSubview(list)
        let listScroll = NSScrollView()
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.hasVerticalScroller = true
        listScroll.drawsBackground = false
        listScroll.documentView = flip

        steps.isEditable = false
        steps.isSelectable = true
        steps.drawsBackground = false
        steps.textContainerInset = NSSize(width: 10, height: 10)
        steps.isVerticallyResizable = true
        steps.autoresizingMask = [.width]
        steps.textContainer?.widthTracksTextView = true
        stepsScroll.translatesAutoresizingMaskIntoConstraints = false
        stepsScroll.hasVerticalScroller = true
        stepsScroll.drawsBackground = true
        stepsScroll.backgroundColor = .textBackgroundColor
        stepsScroll.documentView = steps
        stepsScroll.wantsLayer = true
        stepsScroll.layer?.cornerRadius = 8

        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.translatesAutoresizingMaskIntoConstraints = false
        empty.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: 12)
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.stringValue = "No helpers in the last fifteen minutes. When \(desk) hands work to a helper agent, it shows here as it works."

        for x in [listScroll, heading, stepsScroll, empty] as [NSView] { v.addSubview(x) }
        NSLayoutConstraint.activate([
            listScroll.topAnchor.constraint(equalTo: v.topAnchor, constant: 12),
            listScroll.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
            listScroll.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -12),
            listScroll.widthAnchor.constraint(equalToConstant: 280),
            flip.leadingAnchor.constraint(equalTo: listScroll.contentView.leadingAnchor),
            flip.trailingAnchor.constraint(equalTo: listScroll.contentView.trailingAnchor),
            flip.topAnchor.constraint(equalTo: listScroll.contentView.topAnchor),
            list.topAnchor.constraint(equalTo: flip.topAnchor),
            list.leadingAnchor.constraint(equalTo: flip.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: flip.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: flip.bottomAnchor),
            heading.topAnchor.constraint(equalTo: v.topAnchor, constant: 14),
            heading.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor, constant: 12),
            heading.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
            stepsScroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            stepsScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            stepsScroll.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
            stepsScroll.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -12),
            empty.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            empty.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 40),
            empty.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -40),
        ])
    }

    /// The latest reading. Keeps the chosen helper while it is listed, and
    /// otherwise picks the first (one still working, if any).
    func update(_ hs: [Helpers.Helper], now: Double = Date().timeIntervalSince1970) {
        helpers = hs
        if selected == nil || !hs.contains(where: { $0.id == selected }) { selected = hs.first?.id }
        empty.isHidden = !hs.isEmpty
        for v in [heading, stepsScroll, list.enclosingScrollView].compactMap({ $0 }) { v.isHidden = hs.isEmpty }
        for r in list.arrangedSubviews { r.removeFromSuperview() }
        for h in hs {
            let row = HelperRow(h, now: now, chosen: h.id == selected)
            row.onClick = { [weak self] in self?.selected = h.id; self?.update(self?.helpers ?? []) }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: 268).isActive = true
        }
        showSteps(now: now)
    }

    private func showSteps(now: Double) {
        guard let h = helpers.first(where: { $0.id == selected }) else { steps.string = ""; shownSteps = nil; return }
        heading.stringValue = h.task.isEmpty ? h.kind : "\(h.kind): \(h.task)"
        if shownSteps?.id == h.id, shownSteps?.total == h.total { return }
        // Follows the end while you're at the end; leaves you be when you scrolled up.
        let clip = stepsScroll.contentView
        let atEnd = shownSteps?.id != h.id || clip.bounds.maxY >= steps.frame.height - 24
        let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let t = NSMutableAttributedString()
        for (i, s) in h.steps.enumerated() {
            t.append(NSAttributedString(string: String(format: "%4d  ", h.total - h.steps.count + i + 1),
                                        attributes: [.font: mono, .foregroundColor: NSColor.tertiaryLabelColor]))
            t.append(NSAttributedString(string: s + "\n", attributes: [.font: mono, .foregroundColor: NSColor.labelColor]))
        }
        if h.steps.isEmpty {
            t.append(NSAttributedString(string: "Starting…", attributes: [.font: mono, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        steps.textStorage?.setAttributedString(t)
        shownSteps = (h.id, h.total)
        if atEnd { steps.scrollToEndOfDocument(nil) }
    }
}

/// One helper as a card: its kind and a WORKING or DONE tag, how long ago
/// it last wrote, its task, and its latest step in small type.
final class HelperRow: NSView {
    var onClick: (() -> Void)?
    let ago: NSTextField
    static let height: CGFloat = 70

    init(_ h: Helpers.Helper, now: Double, chosen: Bool) {
        ago = NSTextField(labelWithString: Self.ago(now - h.lastAt))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        let working = h.working(now: now)
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(chosen ? 0.09 : 0.04).cgColor
        layer?.borderWidth = chosen ? 1.5 : 1
        layer?.borderColor = (chosen ? NSColor.controlAccentColor
                              : (working ? NSColor.systemGreen.withAlphaComponent(0.45) : NSColor.separatorColor)).cgColor
        let kind = NSTextField(labelWithString: h.kind)
        kind.font = .systemFont(ofSize: 12.5, weight: .semibold)
        kind.lineBreakMode = .byTruncatingTail
        let tag = HelperTag(working ? "WORKING" : (h.finished ? "DONE" : "QUIET"),
                            color: working ? .systemGreen : .secondaryLabelColor)
        ago.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        ago.textColor = .tertiaryLabelColor
        let task = NSTextField(labelWithString: h.task.isEmpty ? "—" : h.task)
        task.font = .systemFont(ofSize: 11.5)
        task.textColor = .secondaryLabelColor
        task.lineBreakMode = .byTruncatingTail
        let last = NSTextField(labelWithString: h.steps.last ?? "Starting…")
        last.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        last.textColor = .tertiaryLabelColor
        last.lineBreakMode = .byTruncatingTail
        for v in [kind, tag, ago, task, last] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        for v in [kind, task, last] { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            kind.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            kind.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            tag.leadingAnchor.constraint(equalTo: kind.trailingAnchor, constant: 7),
            tag.centerYAnchor.constraint(equalTo: kind.centerYAnchor),
            ago.leadingAnchor.constraint(greaterThanOrEqualTo: tag.trailingAnchor, constant: 6),
            ago.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            ago.firstBaselineAnchor.constraint(equalTo: kind.firstBaselineAnchor),
            task.leadingAnchor.constraint(equalTo: kind.leadingAnchor),
            task.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            task.topAnchor.constraint(equalTo: kind.bottomAnchor, constant: 4),
            last.leadingAnchor.constraint(equalTo: kind.leadingAnchor),
            last.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            last.topAnchor.constraint(equalTo: task.bottomAnchor, constant: 4),
        ])
        toolTip = h.task
    }
    required init?(coder: NSCoder) { nil }

    static func ago(_ s: Double) -> String {
        let s = Int(max(0, s))
        return s < 60 ? "\(s)s" : (s < 3600 ? "\(s / 60)m" : "\(s / 3600)h")
    }
    override func mouseDown(with e: NSEvent) { onClick?() }
}

/// A small capsule of capitals: WORKING in green, DONE in grey.
final class HelperTag: NSView {
    init(_ text: String, color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 9, weight: .bold)
        l.textColor = color
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            l.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            l.topAnchor.constraint(equalTo: topAnchor, constant: 1.5),
            l.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1.5),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

