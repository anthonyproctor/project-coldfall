import AppKit
import ColdfallCore

/// A MOCK, for a picture only (`--activity-demo`): what the right-hand
/// column could show in place of the reader. What needs you, with Answer;
/// the desks at work and their helpers; and what is left of each plan. Not
/// wired to anything yet: it draws whatever it is handed.
final class ActivityPanel: NSView {
    struct Need { let desk: String; let what: String; let ago: String }
    struct Busy { let desk: String; let doing: String; let helpers: Int; let model: String; let ago: String }

    static let width: CGFloat = 340

    init(needs: [Need], busy: [Busy], helpers: [Helpers.Helper], limits: [VendorLimits], now: Double) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let inner = Self.width - 28
        var views: [NSView] = []

        let title = NSTextField(labelWithString: "Activity")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let sum = NSTextField(labelWithString: "\(needs.count) needs you · \(busy.count) working")
        sum.font = .systemFont(ofSize: 11.5); sum.textColor = needs.isEmpty ? .secondaryLabelColor : .systemOrange
        views += [title, sum]

        if !needs.isEmpty {
            views.append(Self.heading("Needs you", count: needs.count))
            for n in needs { views.append(NeedCard(n, width: inner)) }
        }
        if !busy.isEmpty {
            views.append(Self.heading("Working", count: busy.count))
            for b in busy { views.append(BusyCard(b, width: inner)) }
        }
        if !helpers.isEmpty {
            views.append(Self.heading("Helpers", count: helpers.count))
            for h in helpers {
                let c = HelperRow(h, now: now, chosen: false)
                c.widthAnchor.constraint(equalToConstant: inner).isActive = true
                views.append(c)
            }
        }
        if !limits.isEmpty {
            views.append(Self.heading("Quota", count: nil))
            for l in limits { views.append(QuotaCard(l, width: inner)) }
        }
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 8
        s.setCustomSpacing(2, after: title)
        s.setCustomSpacing(14, after: sum)
        for v in views where v is QuotaCard { s.setCustomSpacing(16, after: v) }
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            s.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            s.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
        ])
    }
    required init?(coder: NSCoder) { nil }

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

    static func button(_ title: String, primary: Bool) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11.5, weight: primary ? .semibold : .regular)
        if primary { b.keyEquivalent = "\r" }
        return b
    }
}

/// A desk waiting on you: orange, with Answer and Open Desk.
private final class NeedCard: NSView {
    init(_ n: ActivityPanel.Need, width: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        ActivityPanel.card(self, border: NSColor.systemOrange.withAlphaComponent(0.7), wash: NSColor.systemOrange.withAlphaComponent(0.07))
        let name = NSTextField(labelWithString: n.desk); name.font = .systemFont(ofSize: 12.5, weight: .semibold)
        let tag = HelperTag("NEEDS YOU", color: .systemOrange)
        let ago = NSTextField(labelWithString: n.ago); ago.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular); ago.textColor = .tertiaryLabelColor
        let what = NSTextField(wrappingLabelWithString: n.what); what.font = .systemFont(ofSize: 11.5); what.textColor = .labelColor
        what.preferredMaxLayoutWidth = width - 24
        let answer = ActivityPanel.button("Answer", primary: true)
        let open = ActivityPanel.button("Open Desk", primary: false)
        let buttons = NSStackView(views: [answer, open]); buttons.spacing = 6
        let top = NSStackView(views: [name, tag, NSView(), ago]); top.spacing = 7
        let s = NSStackView(views: [top, what, buttons]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 7
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        top.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            s.topAnchor.constraint(equalTo: topAnchor, constant: 10), s.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

/// A desk at work: what it says it's doing, its helpers and model, and Open.
private final class BusyCard: NSView {
    init(_ b: ActivityPanel.Busy, width: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        ActivityPanel.card(self, border: NSColor.separatorColor, wash: NSColor.labelColor.withAlphaComponent(0.04))
        let name = NSTextField(labelWithString: b.desk); name.font = .systemFont(ofSize: 12.5, weight: .semibold)
        let tag = HelperTag("WORKING", color: .systemGreen)
        let ago = NSTextField(labelWithString: b.ago); ago.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular); ago.textColor = .tertiaryLabelColor
        let doing = NSTextField(labelWithString: b.doing); doing.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        doing.textColor = .secondaryLabelColor; doing.lineBreakMode = .byTruncatingTail
        doing.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let meta = NSTextField(labelWithString: [b.model, b.helpers > 0 ? "\(b.helpers) helpers" : nil].compactMap { $0 }.joined(separator: " · "))
        meta.font = .systemFont(ofSize: 11); meta.textColor = .tertiaryLabelColor
        let open = ActivityPanel.button("Open", primary: false)
        let foot = NSStackView(views: [meta, NSView(), open])
        let top = NSStackView(views: [name, tag, NSView(), ago]); top.spacing = 7
        let s = NSStackView(views: [top, doing, foot]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        for v in [top, doing, foot] { v.widthAnchor.constraint(lessThanOrEqualTo: s.widthAnchor).isActive = true }
        top.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        foot.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            s.topAnchor.constraint(equalTo: topAnchor, constant: 10), s.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { nil }
}
