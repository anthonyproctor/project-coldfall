import AppKit
import ColdfallCore

/// The cards under the notch (`DripCards`): one black tile each, in a row, in
/// the notch's own colours whatever the theme.
final class DripCardsView: NSView {
    var onCard: ((DripCards.Card) -> Void)?
    var onAnswer: ((DripCards.Card, Prompt.Option) -> String?)?
    var onDismiss: ((DripCards.Card) -> Void)?
    var onMore: (() -> Void)?
    private let row = NSStackView()
    private var shown: DripCards.Hand?

    override init(frame: NSRect) {
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        row.orientation = .horizontal; row.alignment = .top; row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.topAnchor.constraint(equalTo: topAnchor), row.leadingAnchor.constraint(equalTo: leadingAnchor),
                                     row.trailingAnchor.constraint(equalTo: trailingAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }
    required init?(coder: NSCoder) { nil }

    /// Redrawn only when they change, so a button isn't replaced under a press.
    func show(_ h: DripCards.Hand) {
        guard h != shown else { return }
        shown = h
        for v in row.arrangedSubviews { row.removeArrangedSubview(v); v.removeFromSuperview() }
        for c in h.cards {
            let t = Tile(c)
            t.onOpen = { [weak self] in self?.onCard?(c) }
            t.onAnswer = { [weak self] o in self?.onAnswer?(c, o) ?? nil }
            t.onDismiss = { [weak self] in self?.onDismiss?(c) }
            row.addArrangedSubview(t)
        }
        if h.cards.isEmpty {
            row.addArrangedSubview(Tile(.init(state: .working, title: "All quiet", what: "Nothing needs you and nothing is running.", label: "")))
        }
        if h.more > 0 {
            let t = Tile(.init(state: .working, title: "\(h.more) more", what: "Open Activity to see them all.", label: ""))
            t.onOpen = { [weak self] in self?.onMore?() }
            row.addArrangedSubview(t)
        }
        layoutSubtreeIfNeeded()
    }

    /// Every press, for the self-test.
    var tiles: [Tile] { row.arrangedSubviews.compactMap { $0 as? Tile } }

    final class Tile: NSView {
        var onOpen: (() -> Void)?
        var onAnswer: ((Prompt.Option) -> String?)?
        var onDismiss: (() -> Void)?
        let card: DripCards.Card
        private let note = NSTextField(wrappingLabelWithString: "")
        private(set) var answers: [AnswerButton] = []

        init(_ c: DripCards.Card) {
            card = c
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            wantsLayer = true
            layer?.cornerRadius = 16
            layer?.cornerCurve = .continuous
            layer?.backgroundColor = .black
            let width: CGFloat = c.options.isEmpty ? 156 : 224, inner = width - 26
            func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, lines: Int) -> NSTextField {
                let l = NSTextField(wrappingLabelWithString: s)
                l.font = .systemFont(ofSize: size, weight: weight); l.textColor = color
                l.maximumNumberOfLines = lines; l.isSelectable = false
                l.preferredMaxLayoutWidth = inner
                l.cell?.truncatesLastVisibleLine = true
                return l
            }
            let ink: NSColor
            switch c.state {
            case .needs: ink = NSColor(srgbRed: 1, green: 0.71, blue: 0.33, alpha: 1)
            case .finished: ink = NSColor(srgbRed: 0.44, green: 0.86, blue: 0.55, alpha: 1)
            case .reminder: ink = NSColor(white: 0.84, alpha: 1)
            case .working: ink = NSColor(srgbRed: 0.56, green: 0.76, blue: 1, alpha: 1)
            }
            // All of a question that can be answered here; a taste of the rest.
            var views: [NSView] = [text(c.title, 13, .semibold, .white, lines: 1),
                                   text(c.what, 11.5, .regular, NSColor(white: 0.74, alpha: 1), lines: c.options.isEmpty ? 3 : 0)]
            if !c.label.isEmpty { views.append(text(c.label, 11.5, .semibold, ink, lines: 2)) }
            for (i, o) in c.options.enumerated() {
                let b = AnswerButton(o.label, main: i == 0, width: inner) { [weak self] in self?.answer(o) }
                answers.append(b); views.append(b)
            }
            if c.need?.dismisses == true {
                views.append(AnswerButton("Dismiss", main: false, width: inner) { [weak self] in self?.onDismiss?() })
            }
            note.font = .systemFont(ofSize: 11); note.textColor = ink; note.isHidden = true; note.isSelectable = false
            note.preferredMaxLayoutWidth = inner
            views.append(note)
            let s = NSStackView(views: views)
            s.orientation = .vertical; s.alignment = .leading; s.spacing = 4
            // Only as tall as what is in it, beside a taller one.
            s.setHuggingPriority(.required, for: .vertical)
            if let l = views.firstIndex(where: { $0 is AnswerButton }) { s.setCustomSpacing(8, after: views[l - 1]) }
            s.translatesAutoresizingMaskIntoConstraints = false
            addSubview(s)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: width),
                s.topAnchor.constraint(equalTo: topAnchor, constant: 11), s.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
                s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13)])
            setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("\(c.title): \(c.what). \(c.label)")
        }
        required init?(coder: NSCoder) { nil }

        func answer(_ o: Prompt.Option) {
            // Once: the next press waits for the card to be drawn again.
            for b in answers { b.off = true }
            if let no = onAnswer?(o) { note.stringValue = no; note.isHidden = false }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onOpen?() } }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for a in trackingAreas { removeTrackingArea(a) }
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { if onOpen != nil { layer?.backgroundColor = NSColor(white: 0.11, alpha: 1).cgColor } }
        override func mouseExited(with event: NSEvent) { layer?.backgroundColor = .black }
    }

    /// A pill whose label wraps: an answer is never shown cut short.
    final class AnswerButton: NSView {
        private let act: () -> Void
        private let fill: NSColor
        var off = false { didSet { alphaValue = off ? 0.4 : 1 } }
        /// Answering one question can slide the next one's Yes under the
        /// pointer, where the second half of a double-click would press it.
        private let drawn = CACurrentMediaTime()
        private var settled: Bool { DripCards.canPress(drawnFor: CACurrentMediaTime() - drawn) }
        init(_ title: String, main: Bool, width: CGFloat, _ act: @escaping () -> Void) {
            self.act = act
            fill = main ? NSColor(srgbRed: 1, green: 0.71, blue: 0.33, alpha: 1) : NSColor(white: 0.21, alpha: 1)
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 11
            layer?.backgroundColor = fill.cgColor
            let l = NSTextField(wrappingLabelWithString: title)
            l.font = .systemFont(ofSize: 11.5, weight: .semibold)
            l.textColor = main ? NSColor(srgbRed: 0.1, green: 0.06, blue: 0.01, alpha: 1) : .white
            l.isSelectable = false; l.preferredMaxLayoutWidth = width - 20
            l.translatesAutoresizingMaskIntoConstraints = false
            translatesAutoresizingMaskIntoConstraints = false
            addSubview(l)
            NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: width),
                                         l.topAnchor.constraint(equalTo: topAnchor, constant: 4), l.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
                                         l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), l.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)])
            setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
        }
        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
        override func mouseDown(with event: NSEvent) { if !off, settled { layer?.backgroundColor = fill.blended(withFraction: 0.25, of: .black)?.cgColor } }
        override func mouseUp(with event: NSEvent) {
            layer?.backgroundColor = fill.cgColor
            if !off, settled, bounds.contains(convert(event.locationInWindow, from: nil)) { act() }
        }
        override func accessibilityPerformPress() -> Bool { guard !off, settled else { return false }; act(); return true }
    }
}
