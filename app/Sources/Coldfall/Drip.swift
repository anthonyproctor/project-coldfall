import AppKit
import ColdfallCore

/// Drip: a small black abominable snowman who lives at the notch and shows,
/// at a glance, what the desks are doing (see `Companion` in the core).
///
/// The notch is a hole in the screen: nothing drawn inside it shows. So he
/// lives in a black wing that extends the notch to the right along the menu
/// bar. At that size only his head and shoulders can be read, so that is what
/// shows there; when a desk needs you he hangs below the wing by his hands,
/// all of him. Pointing at him drops the cards (`DripCards`).
///
/// It is a see-through window laid over the notch and the wing. It never
/// takes the keys and never activates Coldfall on its own; only a click does.
final class DripWindow {
    /// How far right of the notch the window reaches, in notch-layout points
    /// (the wing at its widest, and room for sparkles past it).
    static let side: CGFloat = 112
    /// How far below the notch: room for him to hang.
    static let below: CGFloat = 54

    private var panel: NSPanel?
    let view = DripView()
    var onClick: (() -> Void)? {
        get { view.onClick } set { view.onClick = newValue }
    }
    private var screenObserver: NSObjectProtocol?

    /// The built-in screen's notch, if this Mac has one.
    static func notch() -> CGRect? {
        for s in NSScreen.screens {
            if let n = Notch.find(screenTop: s.frame.maxY, leftEnds: s.auxiliaryTopLeftArea.map { Double($0.maxX) },
                                  rightStarts: s.auxiliaryTopRightArea.map { Double($0.minX) },
                                  inset: Double(s.safeAreaInsets.top)) {
                return CGRect(x: n.x, y: n.y, width: n.width, height: n.height)
            }
        }
        return nil
    }

    func show() {
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                    self?.place()
                }
        }
        place()
    }

    func hide() {
        closeCards()
        hoverTimer?.invalidate(); hoverTimer = nil
        panel?.orderOut(nil)
        view.running = false
        if let o = screenObserver { NotificationCenter.default.removeObserver(o); screenObserver = nil }
    }

    /// While he is being asked something, that is what he shows.
    var talking: CompanionMood? { didSet { if let t = talking { view.mood = t } } }
    var listening = false { didSet { view.listening = listening; if listening { closeCards() } } }

    func set(_ c: Companion) {
        let m = talking ?? c.mood
        if view.mood != m { view.mood = m }
    }

    // MARK: - the cards under him

    /// What to show, asked each second while they are open.
    var cards: (() -> DripCards.Hand)?
    /// A card clicked, and an answer pressed: nil when it was sent, else why not.
    var onCard: ((DripCards.Card) -> Void)?
    var onAnswer: ((DripCards.Card, Prompt.Option) -> String?)?
    var onDismiss: ((DripCards.Card) -> Void)?
    var onMore: (() -> Void)?

    /// Where the pointer is; the self-test says so itself.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    var cardTiles: [DripCardsView.Tile] { hover.isOpen ? cardsView.tiles : [] }
    var cardsFrame: NSRect? { hover.isOpen ? cardsPanel?.frame : nil }
    /// The middle of the wing, on screen.
    var home: NSPoint? { panel.map { NSPoint(x: $0.frame.minX + view.notchWidth + 20, y: $0.frame.maxY - 8) } }

    private var hover = DripCards.Hover()
    private var hoverTimer: Timer?
    private var cardsPanel: NSPanel?
    private let cardsView = DripCardsView()
    private var cardsAt = 0.0

    /// The pointer came onto him: look ten times a second until it has gone
    /// and the cards are shut. Nothing runs otherwise.
    private func watchPointer() {
        guard hoverTimer == nil else { return }
        hoverTimer = Timer.inEveryMode(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.followPointer() }
    }

    private func followPointer() {
        guard let p = panel, p.isVisible else { closeCards(); hoverTimer?.invalidate(); hoverTimer = nil; return }
        let at = pointer(), now = CACurrentMediaTime(), was = hover.isOpen
        var near = view.hot.contains { p.convertToScreen(view.convert($0, to: nil)).insetBy(dx: 0, dy: -1).contains(at) }
        if hover.isOpen, let c = cardsPanel {
            // The cards, him, and the way from one to the other.
            let keep = c.frame.insetBy(dx: -8, dy: -8)
            near = near || keep.contains(at) || (at.y >= keep.maxY && at.x >= min(keep.minX, p.frame.minX) && at.x <= max(keep.maxX, p.frame.maxX))
        }
        if listening { near = false }
        hover.update(near: near, pressed: NSEvent.pressedMouseButtons != 0, at: now)
        if hover.isOpen != was { hover.isOpen ? openCards() : closeCards() }
        if hover.isOpen, now - cardsAt >= 1, NSEvent.pressedMouseButtons == 0 { fillCards() }
        if !hover.isOpen, !near { hoverTimer?.invalidate(); hoverTimer = nil }
    }

    private func openCards() {
        let p = cardsPanel ?? makeCards()
        fillCards()
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.15; p.animator().alphaValue = 1 }
        view.cardsOpen = true
    }

    func closeCards() {
        hover.shut()
        view.cardsOpen = false
        cardsPanel?.orderOut(nil)
    }

    private func fillCards() {
        cardsAt = CACurrentMediaTime()
        guard let c = cardsPanel, let p = panel else { return }
        cardsView.show(cards?() ?? DripCards.Hand(cards: [], more: 0))
        let size = cardsView.fittingSize, n = CGRect(x: p.frame.minX, y: p.frame.maxY - view.notchHeight, width: view.notchWidth, height: view.notchHeight)
        let screen = (NSScreen.screens.first { $0.frame.contains(CGPoint(x: n.midX, y: n.midY)) })?.frame ?? n
        let x = min(max(n.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        let f = NSRect(x: x, y: n.minY - 7 - size.height, width: size.width, height: size.height)
        if c.frame != f { c.setFrame(f, display: true) }
    }

    private func makeCards() -> NSPanel {
        let p = make(cardsView)
        cardsPanel = p
        cardsView.onCard = { [weak self] c in self?.closeCards(); self?.onCard?(c) }
        cardsView.onAnswer = { [weak self] c, o in
            let no = self?.onAnswer?(c, o)
            if no == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if self?.hover.isOpen == true { self?.fillCards() } } }
            return no
        }
        cardsView.onDismiss = { [weak self] c in self?.onDismiss?(c); DispatchQueue.main.async { self?.fillCards() } }
        cardsView.onMore = { [weak self] in self?.closeCards(); self?.onMore?() }
        return p
    }

    /// Over the notch and its wing, or nowhere on a Mac without one.
    private func place() {
        guard let n = Self.notch() else { panel?.orderOut(nil); view.running = false; return }
        let k = n.height / 32
        let frame = NSRect(x: n.minX, y: n.minY - Self.below * k,
                           width: n.width + Self.side * k, height: n.height + Self.below * k)
        let p = panel ?? make(view)
        panel = p
        view.onHover = { [weak self] in self?.watchPointer() }
        p.setFrame(frame, display: true)
        view.notchHeight = n.height
        view.notchWidth = n.width
        p.orderFrontRegardless()
        view.running = true
    }

    private func make(_ content: NSView) -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovable = false
        p.hidesOnDeactivate = false
        // Stays when Coldfall is hidden (Cmd-H), in the background, or its
        // window is minimized: the notch is the one place still on screen.
        p.canHide = false
        p.becomesKeyOnlyIfNeeded = true
        p.contentView = content
        return p
    }
}

/// Draws Drip. Flipped, so y runs down from the top of the screen; the notch
/// spans x from 0 to `notchWidth`, and everything is laid out against a
/// 32-point notch and scaled.
final class DripView: NSView {
    var mood: CompanionMood = .asleep { didSet { if mood != oldValue { needsDisplay = true; retrack() } } }
    var notchHeight: CGFloat = 32 { didSet { needsDisplay = true; retrack() } }
    var notchWidth: CGFloat = 190 { didSet { needsDisplay = true; retrack() } }
    var onClick: (() -> Void)?
    var onHover: (() -> Void)?
    /// The cards are down: he climbs back into the wing, out of their way.
    var cardsOpen = false { didSet { if cardsOpen != oldValue { needsDisplay = true; retrack() } } }
    /// Being asked something: awake, and facing you.
    var listening = false { didSet { if listening != oldValue { needsDisplay = true; retrack() } } }
    static var portrait: NSImage? { walk.0 }
    /// A fixed moment to draw, for snapshots; nil means the clock.
    var frozenAt: Double?
    var running = false {
        didSet {
            guard running != oldValue else { return }
            timer?.invalidate(); timer = nil
            if running {
                timer = Timer.inEveryMode(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
            }
        }
    }
    private var timer: Timer?
    private var lastDraw = 0.0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func resetCursorRects() { for r in hot { addCursorRect(r, cursor: .pointingHand) } }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Asleep, he breathes slowly: no need for thirty frames a second.
    private func tick() {
        // Nobody can see him (display asleep, screen locked, covered): no frames.
        guard window?.occlusionState.contains(.visible) ?? false else { return }
        let now = CACurrentMediaTime()
        let every = mood == .asleep && !listening || reduceMotion ? 1.0 / 8 : 1.0 / 30
        if now - lastDraw >= every { lastDraw = now; needsDisplay = true }
    }

    /// Scale from the 32-point notch the drawing is laid out on.
    private var k: CGFloat { notchHeight / 32 }
    /// The notch's right edge, in layout points.
    private var edge: CGFloat { notchWidth / k }
    private var wingTarget: CGFloat { mood == .asleep && !listening ? 56 : 82 }
    /// Hanging below the wing, all of him.
    private var hangs: Bool { mood == .needs && !cardsOpen && !listening }

    /// Where he and the notch are: what a pointer has to be on. Only this,
    /// not the see-through rest of the window.
    var hot: [NSRect] {
        var r = [NSRect(x: 0, y: 0, width: notchWidth + wingTarget * k, height: notchHeight)]
        if hangs { r.append(NSRect(x: notchWidth + (wingTarget / 2 - 20) * k, y: notchHeight, width: 40 * k, height: 48 * k)) }
        return r
    }

    private func retrack() {
        updateTrackingAreas()
        window?.invalidateCursorRects(for: self)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        for r in hot { addTrackingArea(NSTrackingArea(rect: r, options: [.mouseEnteredAndExited, .activeAlways], owner: self)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        let t = frozenAt ?? (reduceMotion ? 1.2 : CACurrentMediaTime())
        g.saveGState()
        g.scaleBy(x: k, y: k)
        draw(in: g, t: t, edge: edge)
        g.restoreGState()
    }

    /// For snapshots: each mood beside a stand-in notch over a stand-in
    /// wallpaper, side by side, at three times size, each at a moment that
    /// shows it well. The notch is painted over last, as the real one hides
    /// whatever is drawn there. With `cards`, one screen with them down.
    static func sheet(cards: DripCards.Hand? = nil) -> NSBitmapImageRep {
        let moods: [(CompanionMood, Double)] = cards != nil ? [(.needs, 0.25)] : [(.working, 0.3), (.done, 0.15), (.needs, 0.25), (.asleep, 0.5)]
        let nw: CGFloat = 190
        let deck = DripCardsView()
        if let c = cards { deck.show(c); deck.setFrameSize(deck.fittingSize); deck.layoutSubtreeIfNeeded() }
        let cell = NSSize(width: cards == nil ? nw + DripWindow.side + 40 : max(deck.frame.width + 60, nw + DripWindow.side + 260),
                          height: 32 + DripWindow.below + 10 + (cards == nil ? 0 : deck.frame.height)), scale: CGFloat = 3
        let px = NSSize(width: cell.width * CGFloat(moods.count) * scale, height: cell.height * scale)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px.width), pixelsHigh: Int(px.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: cell.width * CGFloat(moods.count), height: cell.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (i, (m, t)) in moods.enumerated() {
            let x0 = CGFloat(i) * cell.width
            NSColor(calibratedRed: 0.80, green: 0.45, blue: 0.36, alpha: 1).setFill()
            NSRect(x: x0, y: 0, width: cell.width, height: cell.height).fill()
            NSColor(calibratedWhite: 0.05, alpha: 0.25).setFill()
            NSRect(x: x0, y: cell.height - 32, width: cell.width, height: 32).fill()
            // Stand-in menu bar icons right of the notch, to see what the wing covers.
            let nx = cards == nil ? x0 + 20 : (cell.width - nw) / 2
            NSColor(calibratedWhite: 1, alpha: 0.75).setFill()
            for j in 0..<6 { NSRect(x: nx + nw + 14 + CGFloat(j) * 22, y: cell.height - 20, width: 10, height: 8).fill() }
            let v = DripView(frame: NSRect(x: 0, y: 0, width: nw + DripWindow.side, height: 32 + DripWindow.below))
            v.notchWidth = nw
            v.mood = m; v.frozenAt = t; v.cardsOpen = cards != nil
            let r = NSRect(x: nx, y: cell.height - 32 - DripWindow.below, width: v.frame.width, height: v.frame.height)
            NSGraphicsContext.saveGraphicsState()
            let tr = NSAffineTransform()
            tr.translateX(by: r.minX, yBy: r.maxY); tr.scaleX(by: 1, yBy: -1); tr.concat()
            if let cg = NSGraphicsContext.current?.cgContext {
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            }
            v.draw(v.bounds)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: nx, y: cell.height - 32, width: nw, height: 40), xRadius: 9, yRadius: 9).fill()
            NSRect(x: nx, y: cell.height - 20, width: nw, height: 20).fill()
            NSColor(calibratedWhite: 0.09, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: nx + nw / 2 - 3.4, y: cell.height - 11 - 3.4, width: 6.8, height: 6.8)).fill()
            if cards != nil {
                let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(deck.frame.width * scale), pixelsHigh: Int(deck.frame.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                b.size = deck.frame.size
                deck.cacheDisplay(in: deck.bounds, to: b)
                b.draw(in: NSRect(x: (cell.width - deck.frame.width) / 2, y: cell.height - 39 - deck.frame.height, width: deck.frame.width, height: deck.frame.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                let label = NSAttributedString(string: m.rawValue, attributes: [
                    .font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.85)])
                label.draw(at: NSPoint(x: x0 + 6, y: 4))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // MARK: - drawing, in notch points (the notch is 32 tall and ends at `edge`)

    private static func art(_ b64: String) -> NSImage? { Data(base64Encoded: b64).flatMap(NSImage.init(data:)) }
    private static let walk = (art(DripArt.walk), art(DripArt.walkBlink)), peek = (art(DripArt.peek), art(DripArt.peekBlink)),
                       hang = (art(DripArt.hang), art(DripArt.hangBlink)), cheer = art(DripArt.cheer), sleep = art(DripArt.sleep)

    /// How far the wing reaches past the notch: narrower while he sleeps.
    private var wing: CGFloat = 56

    /// The notch, carried on to the right along the menu bar: square at the
    /// screen's top edge, its bottom in line with the notch's, rounded at the
    /// far end with the same outward flare the notch has at the top.
    private func drawWing(_ g: CGContext, edge: CGFloat, width w: CGFloat) {
        let r: CGFloat = 9, f: CGFloat = 6, h: CGFloat = 32
        let xr = edge + w
        g.setFillColor(.black)
        g.move(to: CGPoint(x: edge - 14, y: 0))
        g.addLine(to: CGPoint(x: xr + f, y: 0))
        g.addQuadCurve(to: CGPoint(x: xr, y: f), control: CGPoint(x: xr, y: 0))
        g.addLine(to: CGPoint(x: xr, y: h - r))
        g.addQuadCurve(to: CGPoint(x: xr - r, y: h), control: CGPoint(x: xr, y: h))
        g.addLine(to: CGPoint(x: edge - 14, y: h))
        g.closePath(); g.fillPath()
    }

    /// One picture, `h` tall, turned about its anchor: his feet, or his hands
    /// when he hangs. `flip` -1 faces him the other way.
    private func put(_ g: CGContext, _ img: NSImage?, x: CGFloat, y: CGFloat, h: CGFloat, turn: CGFloat = 0, flip: CGFloat = 1, squash: CGFloat = 1, byHands: Bool = false) {
        guard let img, img.size.height > 0 else { return }
        let w = h * img.size.width / img.size.height
        g.saveGState()
        g.translateBy(x: x, y: y); g.rotate(by: turn); g.scaleBy(x: flip * squash, y: 1 / squash)
        img.draw(in: NSRect(x: -w / 2, y: byHands ? 0 : -h, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1,
                 respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
        g.restoreGState()
    }

    private func draw(in g: CGContext, t: Double, edge: CGFloat) {
        wing = frozenAt != nil ? wingTarget : wing + (wingTarget - wing) * 0.12
        drawWing(g, edge: edge, width: wing)
        let mid = edge + wing / 2 - 2
        let blinks = frozenAt == nil && t.truncatingRemainder(dividingBy: 3.7) < 0.13
        func inWing(_ f: () -> Void) {
            g.saveGState()
            g.clip(to: CGRect(x: edge - 24, y: 0, width: wing + 23, height: 31.5)); f()
            g.restoreGState()
        }
        switch mood {
        case .working:
            // Stomping from one end of the wing to the other, half into the notch.
            let step = CGFloat(sin(t * 5))
            inWing {
                put(g, blinks ? Self.walk.1 : Self.walk.0, x: mid + 17 * CGFloat(sin(t * 0.7)), y: 59 - abs(step) * 1.6, h: 56,
                    turn: step * 0.05, flip: cos(t * 0.7) > 0 ? -1 : 1)
            }
        case .done:
            let p = (t * 1.4).truncatingRemainder(dividingBy: 1)
            inWing { put(g, Self.cheer, x: mid, y: 50 - CGFloat(sin(p * .pi)) * 2, h: 48, squash: p < 0.15 ? 1.05 : 1) }
            sparkles(g, t: t, x: mid, y: 8)
        case .needs:
            if hangs {
                put(g, blinks ? Self.hang.1 : Self.hang.0, x: mid, y: 29.5, h: 50, turn: CGFloat(sin(t * 2.2)) * 0.09, byHands: true)
                bang(g, t: t, x: mid + 26, y: 46)
            } else {
                inWing { put(g, blinks ? Self.peek.1 : Self.peek.0, x: mid - 4, y: -6 + CGFloat(sin(t * 3)) * 0.6, h: 60, byHands: true) }
                bang(g, t: t, x: mid + 25, y: 9)
            }
        case .asleep where listening:
            inWing { put(g, blinks ? Self.walk.1 : Self.walk.0, x: mid, y: 59 + CGFloat(sin(t * 1.6)) * 0.5, h: 56, turn: CGFloat(sin(t * 0.8)) * 0.02) }
        case .asleep:
            put(g, Self.sleep, x: mid - 2, y: 31.5, h: 21, squash: 1 + CGFloat(sin(t * 1.4)) * 0.025)
            zs(g, t: t, x: mid + 14, y: 17)
        }
    }

    private func sparkles(_ g: CGContext, t: Double, x: CGFloat, y: CGFloat) {
        g.setFillColor(CGColor(red: 1, green: 0.91, blue: 0.65, alpha: 1))
        for (dx, dy, ph) in [(-28.0, 4.0, 0.0), (27, 1, 1.3), (-27, 17, 2.4), (26, 16, 3.1)] {
            let a = max(0, sin(t * 5 + ph)); if a <= 0 { continue }
            let s = CGFloat(1.5 + a * 2.2), c = CGPoint(x: x + CGFloat(dx), y: y + CGFloat(dy))
            g.setAlpha(CGFloat(a))
            g.move(to: CGPoint(x: c.x, y: c.y - s))
            for (px, py) in [(0.3, -0.3), (1, 0), (0.3, 0.3), (0, 1), (-0.3, 0.3), (-1, 0), (-0.3, -0.3)] {
                g.addLine(to: CGPoint(x: c.x + s * px, y: c.y + s * py))
            }
            g.closePath(); g.fillPath()
        }
        g.setAlpha(1)
    }

    private func bang(_ g: CGContext, t: Double, x: CGFloat, y: CGFloat) {
        g.setAlpha(CGFloat(0.55 + 0.45 * sin(t * 7)))
        g.setFillColor(CGColor(red: 1.0, green: 0.71, blue: 0.33, alpha: 1))
        g.fill(CGRect(x: x, y: y, width: 2.4, height: 7))
        g.fill(CGRect(x: x, y: y + 9, width: 2.4, height: 2.4))
        g.setAlpha(1)
    }

    /// Small z's rising off him asleep, inside the wing.
    private func zs(_ g: CGContext, t: Double, x: CGFloat, y: CGFloat) {
        for i in 0..<3 {
            let p = (t * 0.45 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let size = CGFloat(4 + p * 3)
            let s = NSAttributedString(string: "z", attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: NSColor(calibratedRed: 0.91, green: 0.93, blue: 0.98, alpha: CGFloat(max(0, 1 - p) * 0.9)),
            ])
            s.draw(at: NSPoint(x: x + CGFloat(p) * 5, y: y - CGFloat(p) * 7 - size))
        }
    }
}
