import AppKit
import ColdfallCore

/// Activity, in the right-hand column in place of the reader (View ▸ Show
/// Activity, ⌥⌘A): what needs you, with its answers as buttons; the desks at
/// work; helpers working on any desk; and what is left of each plan. The
/// controller hands it fresh values about once a second while it shows
/// (see ActivityModel in the core); it keeps its scroll position.
final class ActivityView: NSView {
    var onAnswer: ((String, Prompt, Prompt.Option) -> String?)?
    var onOpen: ((String) -> Void)?
    var onNeedsYou: (() -> Void)?
    /// A card's main button, for what isn't a question; and Dismiss.
    var onMain: ((ActivityModel.Need) -> Void)?
    var onDismiss: ((ActivityModel.Need) -> Void)?
    var onHelpers: ((String) -> Void)?

    private let scroll = NSScrollView()
    private let doc = FlippedView()
    private let stack = NSStackView()
    private var drawn: ActivityModel.Drawn?
    /// The "20s" labels, in the order drawn: needs, busy, helpers.
    private var times: [NSTextField] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = doc
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -16),
        ])
        restyle()
    }
    required init?(coder: NSCoder) { nil }

    func restyle() { layer?.backgroundColor = Theme.ui.sidebar.cgColor }

    func update(needs: [ActivityModel.Need], busy: [ActivityModel.Busy], helpers: [Helpers.Helper],
                limits: [VendorLimits], now: Double = Date().timeIntervalSince1970) {
        let next = ActivityModel.Drawn(needs: needs, busy: busy, helpers: helpers, limits: limits, now: now)
        // In the order drawn: what waits, then reminders.
        let needs = needs.filter(\.waits) + needs.filter { !$0.waits }
        let ago = (needs.map(\.since) + busy.map(\.since) + helpers.map { Optional($0.lastAt) }).map { ActivityModel.ago($0, now: now) }
        if next == drawn {
            for (l, t) in zip(times, ago) where l.stringValue != t { l.stringValue = t }
            return
        }
        // Not under a press: the button would go before it was let go of.
        // The next second draws it.
        if drawn != nil, NSEvent.pressedMouseButtons != 0 { return }
        drawn = next
        times = []
        for v in stack.arrangedSubviews { v.removeFromSuperview() }
        func add(_ v: NSView, fill: Bool = true) {
            stack.addArrangedSubview(v)
            if fill { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        }
        let title = NSTextField(labelWithString: "Activity")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let waiting = needs.filter(\.waits), notes = needs.filter { !$0.waits }
        let sum = NSTextField(labelWithString: ActivityModel.summary(needs: waiting.count, busy: busy.count, reminders: notes.count))
        sum.font = .systemFont(ofSize: 11.5)
        sum.textColor = waiting.isEmpty ? .secondaryLabelColor : .systemOrange
        add(title, fill: false); add(sum, fill: false)
        stack.setCustomSpacing(2, after: title)
        stack.setCustomSpacing(10, after: sum)

        func cards(_ list: [ActivityModel.Need]) {
            for n in list {
                let c = NeedCard(n, now: now)
                times.append(c.ago)
                c.onOption = { [weak self] o in
                    guard let asked = n.prompt else { return }
                    // Couldn't be pressed (it has moved on): Needs You has what it asks now.
                    if self?.onAnswer?(n.desk, asked, o) != nil { NSSound.beep(); self?.onNeedsYou?() }
                }
                c.onOpen = { [weak self] in self?.onOpen?(n.desk) }
                c.onMain = { [weak self] in self?.onMain?(n) }
                c.onDismiss = { [weak self] in self?.onDismiss?(n) }
                add(c)
            }
        }
        if !waiting.isEmpty { add(Self.heading("Needs you", count: waiting.count)); cards(waiting) }
        if !notes.isEmpty { add(Self.heading("Reminders", count: notes.count)); cards(notes) }
        if !busy.isEmpty {
            add(Self.heading("Working", count: busy.count))
            for b in busy {
                let c = BusyCard(b, now: now)
                times.append(c.ago)
                c.onOpen = { [weak self] in self?.onOpen?(b.desk) }
                c.onHelpers = b.helpers > 0 ? { [weak self] in self?.onHelpers?(b.desk) } : nil
                add(c)
            }
        }
        if !helpers.isEmpty {
            add(Self.heading("Helpers", count: helpers.count))
            for h in helpers {
                let c = HelperRow(h, now: now, chosen: false)
                times.append(c.ago)
                let desk = h.kind.components(separatedBy: " · ").first ?? ""
                c.onClick = { [weak self] in self?.onHelpers?(desk) }
                add(c)
            }
        }
        if needs.isEmpty && busy.isEmpty {
            let quiet = NSTextField(wrappingLabelWithString: "When a desk stops on a question it shows here with its answers, and desks at work show what they're on.")
            quiet.font = .systemFont(ofSize: 11.5)
            quiet.textColor = .tertiaryLabelColor
            add(quiet)
        }
        if !limits.isEmpty {
            add(Self.heading("Quota", count: nil))
            for l in limits {
                let q = QuotaCard(l, width: nil)
                add(q)
                stack.setCustomSpacing(16, after: q)
            }
        }
    }

    static func heading(_ s: String, count: Int?) -> NSView {
        let l = NSTextField(labelWithString: s.uppercased() + (count.map { "  \($0)" } ?? ""))
        l.font = .systemFont(ofSize: 10.5, weight: .semibold)
        l.textColor = .tertiaryLabelColor
        let wrap = NSView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        l.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: wrap.leadingAnchor), l.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor),
            l.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8), l.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
        ])
        return wrap
    }

    static func card(_ v: NSView, border: NSColor, wash: NSColor) {
        v.wantsLayer = true
        v.layer?.cornerRadius = 9
        v.layer?.borderWidth = 1
        v.layer?.borderColor = border.cgColor
        v.layer?.backgroundColor = wash.cgColor
    }

    static func button(_ title: String, primary: Bool, target: AnyObject, action: Selector) -> NSButton {
        let b = NSButton(title: title.count > 44 ? String(title.prefix(43)) + "…" : title, target: target, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11.5, weight: primary ? .semibold : .regular)
        b.toolTip = title
        return b
    }

    static func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, mono: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }
}

/// A desk waiting on you: orange; its answers as buttons when there are few
/// enough, then Open Desk. Anything else goes straight to what it is about.
/// A reminder is grey: nothing is held up by it.
private final class NeedCard: NSView {
    var onOption: ((Prompt.Option) -> Void)?
    var onOpen: (() -> Void)?
    var onMain: (() -> Void)?
    var onDismiss: (() -> Void)?
    private var options: [Prompt.Option] = []
    let ago = ActivityView.label("", size: 10.5, color: .tertiaryLabelColor)

    init(_ n: ActivityModel.Need, now: Double) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        options = n.options
        let ink: NSColor = n.waits ? .systemOrange : .secondaryLabelColor
        ActivityView.card(self, border: ink.withAlphaComponent(n.waits ? 0.7 : 0.35), wash: ink.withAlphaComponent(0.07))
        let name = ActivityView.label(n.title, size: 12.5, weight: .semibold)
        let tag = HelperTag(n.tag, color: ink)
        tag.isHidden = n.kind == .reminder      // the title says it
        ago.stringValue = ActivityModel.ago(n.since, now: now)
        let what = NSTextField(wrappingLabelWithString: n.what)
        what.font = .systemFont(ofSize: 11.5)
        what.maximumNumberOfLines = 4
        what.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var buttons: [NSView] = []
        for (i, o) in n.options.enumerated() {
            let b = ActivityView.button(o.label, primary: i == 0, target: self, action: #selector(pick(_:)))
            b.tag = i
            buttons.append(b)
        }
        if let m = n.main { buttons.append(ActivityView.button(m, primary: true, target: self, action: #selector(goMain))) }
        if n.isDesk { buttons.append(ActivityView.button("Open Desk", primary: false, target: self, action: #selector(open))) }
        if n.dismisses { buttons.append(ActivityView.button("Dismiss", primary: false, target: self, action: #selector(dismiss))) }
        let row = NSStackView(views: buttons); row.spacing = 6
        // Long answers go one under another rather than off the edge.
        if n.options.count > 1 { row.orientation = .vertical; row.alignment = .leading }
        let top = NSStackView(views: [name, tag, NSView(), ago]); top.spacing = 7
        let s = NSStackView(views: [top, what, row]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 7
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        top.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        what.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: topAnchor, constant: 10), s.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { nil }
    @objc private func pick(_ b: NSButton) { if options.indices.contains(b.tag) { onOption?(options[b.tag]) } }
    @objc private func open() { onOpen?() }
    @objc private func goMain() { onMain?() }
    @objc private func dismiss() { onDismiss?() }
}

/// A desk at work: what it says it's doing, its model and helpers, and Open.
private final class BusyCard: NSView {
    var onOpen: (() -> Void)?
    var onHelpers: (() -> Void)?
    let ago = ActivityView.label("", size: 10.5, color: .tertiaryLabelColor)

    init(_ b: ActivityModel.Busy, now: Double) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        ActivityView.card(self, border: NSColor.separatorColor, wash: NSColor.labelColor.withAlphaComponent(0.04))
        let name = ActivityView.label(b.desk, size: 12.5, weight: .semibold)
        let tag = HelperTag("WORKING", color: .systemGreen)
        ago.stringValue = ActivityModel.ago(b.since, now: now)
        let doing = ActivityView.label(b.doing, size: 10.5, color: .secondaryLabelColor, mono: true)
        let meta = ActivityView.label([b.model, b.helpers > 0 ? (b.helpers == 1 ? "1 helper" : "\(b.helpers) helpers") : nil]
                                        .compactMap { $0 }.joined(separator: " · "), size: 11, color: .tertiaryLabelColor)
        var right: [NSView] = []
        if b.helpers > 0 { right.append(ActivityView.button("Helpers", primary: false, target: self, action: #selector(helpers))) }
        right.append(ActivityView.button("Open", primary: false, target: self, action: #selector(open)))
        let foot = NSStackView(views: [meta, NSView()] + right); foot.spacing = 6
        let top = NSStackView(views: [name, tag, NSView(), ago]); top.spacing = 7
        let s = NSStackView(views: [top, doing, foot]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        for v in [top, foot] { v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
        doing.widthAnchor.constraint(lessThanOrEqualTo: s.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: topAnchor, constant: 10), s.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { nil }
    @objc private func open() { onOpen?() }
    @objc private func helpers() { onHelpers?() }
}
