import Foundation

/// When the hub (coldfall-hub) tells the phone about a desk, from the
/// activity it sees on every desk it lists, its own machine's and the Mac's:
/// one notification when a desk starts needing you, and one when a desk that
/// was working is done. The first look at a desk says nothing: where a desk
/// already stands when the hub starts isn't news.
public struct HubAlerts {
    private var last: [String: String] = [:]
    public init() {}

    /// `now`: each desk's activity ("blocked", "ready", "working", "quiet").
    public mutating func changes(_ now: [String: String]) -> [(desk: String, kind: WebPush.Kind)] {
        var out: [(String, WebPush.Kind)] = []
        for (desk, a) in now.sorted(by: { $0.key < $1.key }) {
            guard let before = last[desk], before != a else { continue }
            if a == "blocked" { out.append((desk, .needs)) }
            else if a == "ready", before == "working" { out.append((desk, .done)) }
        }
        last = now
        return out
    }
}
