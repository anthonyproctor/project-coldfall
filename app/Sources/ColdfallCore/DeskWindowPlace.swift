import Foundation

/// Where a desk's own window goes (Open in New Window). Frames are
/// x, y, width, height in screen points, bottom-left origin, as AppKit has them.
public enum DeskWindowPlace {
    public static let size = (width: 960.0, height: 720.0)
    public static let least = (width: 420.0, height: 300.0)

    /// The frame a desk's window opens with. A saved frame, when enough of
    /// it is still on a screen (a display can be gone since). Otherwise
    /// centred on a screen other than the main window's, since a desk is
    /// put in its own window to be on the other screen; with one screen, on
    /// that one, offset so it doesn't sit exactly over the main window.
    public static func frame(saved: [Double]?, screens: [[Double]], mainWindow: [Double]?) -> [Double] {
        if let f = saved, f.count == 4, f[2] >= least.width, f[3] >= least.height,
           screens.contains(where: { overlap(f, $0) >= 0.5 * f[2] * f[3] }) {
            return f
        }
        guard !screens.isEmpty else { return [100, 100, size.width, size.height] }
        let home = mainWindow.flatMap { m in screens.max { overlap(m, $0) < overlap(m, $1) } }
        let other = screens.first { $0 != home }
        let s = other ?? home ?? screens[0]
        let w = min(size.width, s[2] - 40), h = min(size.height, s[3] - 40)
        var x = s[0] + (s[2] - w) / 2, y = s[1] + (s[3] - h) / 2
        if other == nil { x = min(x + 60, s[0] + s[2] - w); y = max(y - 60, s[1]) }
        return [x, y, w, h]
    }

    /// The area two frames share.
    static func overlap(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == 4, b.count == 4 else { return 0 }
        let w = min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0])
        let h = min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1])
        return w > 0 && h > 0 ? w * h : 0
    }
}
