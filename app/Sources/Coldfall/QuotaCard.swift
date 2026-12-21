import AppKit
import ColdfallCore

/// One vendor's quota as a card: its name and how fresh the reading is, then
/// each window as a line of words over a thin bar (see QuotaRow in the core).
/// The Plans tab and the Activity panel both use it.
final class QuotaCard: NSView {
    static let width: CGFloat = 340

    init(_ l: VendorLimits, width: CGFloat? = QuotaCard.width) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let name = NSTextField(labelWithString: l.title)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        let by = NSTextField(labelWithString: l.byline)
        by.font = .systemFont(ofSize: 11)
        by.textColor = .tertiaryLabelColor
        let head = NSStackView(views: [name, NSView(), by])
        head.orientation = .horizontal
        var views: [NSView] = [head]
        let rows = l.rows()
        if rows.isEmpty {
            let none = NSTextField(labelWithString: "No live window: the last reading is from a cycle that has reset.")
            none.font = .systemFont(ofSize: 11); none.textColor = .secondaryLabelColor
            views.append(none)
        }
        for r in rows {
            let label = NSTextField(labelWithString: r.label)
            label.font = .systemFont(ofSize: 12)
            let reset = NSTextField(labelWithString: r.resets ?? "")
            reset.font = .systemFont(ofSize: 11); reset.textColor = .secondaryLabelColor
            let used = NSTextField(labelWithString: r.used)
            used.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            let line = NSStackView(views: [label, NSView(), reset, used])
            line.orientation = .horizontal
            line.spacing = 10
            let bar = QuotaBar(pct: r.pct, level: r.level)
            let block = NSStackView(views: [line, bar])
            block.orientation = .vertical
            block.alignment = .leading
            block.spacing = 5
            for v in [line, bar] { v.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true }
            views.append(block)
        }
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 10
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        for v in views { v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
        if let width { widthAnchor.constraint(equalToConstant: width).isActive = true }
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: topAnchor),
            s.bottomAnchor.constraint(equalTo: bottomAnchor),
            s.leadingAnchor.constraint(equalTo: leadingAnchor),
            s.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

/// A thin rounded bar: green while there's room, orange from 60%, red from 85%.
final class QuotaBar: NSView {
    let pct: Double
    let level: QuotaRow.Level
    init(pct: Double, level: QuotaRow.Level) {
        self.pct = pct; self.level = level
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 5).isActive = true
    }
    required init?(coder: NSCoder) { nil }

    static func color(_ l: QuotaRow.Level) -> NSColor {
        switch l { case .fine: return .systemGreen; case .warm: return .systemOrange; case .hot: return .systemRed }
    }

    override func draw(_ dirty: NSRect) {
        let r = bounds
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        let w = max(pct > 0 ? r.height : 0, r.width * CGFloat(max(0, min(100, pct)) / 100))
        guard w > 0 else { return }
        Self.color(level).setFill()
        NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: w, height: r.height),
                     xRadius: r.height / 2, yRadius: r.height / 2).fill()
    }
}
