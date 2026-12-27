// Saying so when a new agent appears.
//
// An agent file added to a folder your desks work in showed up only under
// Settings, Agents, for whoever thought to look. Now Needs You asks once
// whether to give it a desk. What was already there when a folder is first
// looked at is never asked about, and neither is an agent some desk starts,
// by name or through a script of its own.

import Foundation

public enum NewAgents {
    /// The agent files known in each folder: asked about, or there before.
    public typealias Known = [String: [String]]

    public struct Found: Equatable {
        public let folder: String, file: String, agent: DiscoveredAgent
        public init(folder: String, file: String, agent: DiscoveredAgent) { self.folder = folder; self.file = file; self.agent = agent }
        /// What a card's button hands back.
        public var key: String { "agent\u{1}" + folder + "\u{1}" + file }
        public static func == (a: Found, b: Found) -> Bool { a.key == b.key && a.agent.name == b.agent.name && a.agent.description == b.agent.description }
        /// The question on its card.
        public var text: String {
            let d = (agent.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let what = d.count > 220 ? d.prefix(220).trimmingCharacters(in: .whitespaces) + "…" : d
            return (what.isEmpty ? "" : what + "\n\n") + "Add a desk for it? If it only helps other agents, it doesn't need one."
        }
    }

    static let places = [(dir: ".claude/agents", suffix: ".md", runtime: "claude"), (dir: ".github/agents", suffix: ".agent.md", runtime: "copilot")]
    /// A file still being written, or whose desk is being added by the same
    /// script, gets this long to settle.
    public static let settle: TimeInterval = 60
    /// Switching branch can bring a dozen at once.
    public static let most = 3

    /// The folders to look in: where agent desks on this Mac work.
    public static func folders(_ desks: [Desk]) -> [String] {
        var out: [String] = []
        for d in desks where !d.hidden && d.runtime != "shell" && d.host == nil && !out.contains(d.resolvedCwd) { out.append(d.resolvedCwd) }
        return out
    }

    /// Names are listed each time; a file is opened only when it's new.
    public static func look(folders: [String], known: Known, desks: [Desk], now: Date = Date()) -> (known: Known, found: [Found]) {
        var known = known, found: [Found] = []
        let fm = FileManager.default
        for folder in folders {
            var files: [(file: String, path: String, suffix: String, runtime: String)] = []
            for p in places {
                let dir = (folder as NSString).appendingPathComponent(p.dir)
                for f in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() where f.hasSuffix(p.suffix) && !f.hasPrefix(".") {
                    files.append((p.dir + "/" + f, (dir as NSString).appendingPathComponent(f), p.suffix, p.runtime))
                }
            }
            guard var had = known[folder].map(Set.init) else { known[folder] = files.map(\.file); continue }
            for f in files where !had.contains(f.file) {
                guard let at = (try? fm.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date, now.timeIntervalSince(at) >= settle,
                      let a = Discovery.agent(at: f.path, suffix: f.suffix, runtime: f.runtime) else { continue }
                if Discovery.hasDesk(a, desks: desks) { had.insert(f.file); continue }
                // It becomes a desk's name, so it has to be one.
                guard validName(a.name) else { continue }
                if found.count < most, !found.contains(where: { $0.agent.name == a.name }) { found.append(Found(folder: folder, file: f.file, agent: a)) }
            }
            if had.count != known[folder]?.count { known[folder] = had.sorted() }
        }
        return (known, found)
    }

    static func validName(_ n: String) -> Bool {
        !n.isEmpty && n.count <= 48 && !n.hasPrefix("-") && n.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }
    }

    /// Settled, by adding its desk or saying not now.
    public static func settled(_ f: Found, in known: Known) -> Known {
        var k = known
        if k[f.folder]?.contains(f.file) != true { k[f.folder, default: []].append(f.file) }
        return k
    }
}
