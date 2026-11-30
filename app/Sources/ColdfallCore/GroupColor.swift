import Foundation

/// The colour of a group's letter tile in the sidebar.
///
/// Colours used to come from a hash of the group's name into eight muted
/// colours, so two groups could land on the same one, or on two greens that
/// were hard to tell apart. Now each group gets its own, handed out in the
/// order groups first appear in desks.toml, from hues spaced around the wheel
/// and ordered so the first few are as far apart as possible. A group added
/// later takes the next colour, so the others keep theirs.
public enum GroupColor {
    /// Orange, green, purple, pink, teal, then blue, red, gold. The first
    /// three are 100 degrees of hue apart and the first five 55, the most any
    /// three or five of these can be. All carry white bold letters (contrast 3:1 or more).
    public static let palette: [UInt32] = [
        0xD9731F, 0x3A9A48, 0x8B52D6, 0xCC3F8C, 0x14929A, 0x3D6FE0, 0xD64545, 0xB08410,
    ]

    /// Each name's colour. `names` in the order groups first appear (repeats
    /// are fine); past eight groups the colours go round again.
    public static func assign(_ names: [String]) -> [String: UInt32] {
        var out: [String: UInt32] = [:]
        for n in names where out[n] == nil {
            out[n] = palette[out.count % palette.count]
        }
        return out
    }
}
