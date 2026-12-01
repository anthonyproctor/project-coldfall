import Foundation

/// Programs a desk started that outlive their place in its process tree.
///
/// An Android emulator or a headless browser often detaches, or keeps going
/// after the desk that started it has stopped, and then nothing owns it:
/// Activity Monitor shows a "qemu-system-aarch64" with no hint of where it
/// came from. Coldfall sees each desk's tree on every memory reading, so it
/// remembers what it saw there (pid, program and start time, so a pid used
/// again by something else is never mistaken for it) and can say afterwards
/// which desk left it behind.
public struct Leftovers {
    public struct Seen: Equatable {
        public let desk: String, path: String, start: Double
    }
    public private(set) var seen: [Int32: Seen] = [:]
    public init() {}

    /// When a process started (seconds since 1970), or nil when it's gone.
    public static func startTime(_ pid: Int32) -> Double? {
        var info = proc_bsdinfo()
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard n == Int32(MemoryLayout<proc_bsdinfo>.size) else { return nil }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }

    /// Note every process now under a desk (`desks`: each desk's root pids),
    /// except the roots themselves, and forget what has ended.
    public mutating func observe(_ procs: [MacMemory.Proc], desks: [String: [Int32]],
                                 start: (Int32) -> Double? = Leftovers.startTime) {
        var kids: [Int32: [Int32]] = [:]
        var path: [Int32: String] = [:]
        for p in procs { kids[p.ppid, default: []].append(p.pid); path[p.pid] = p.path }
        // Forget the ended, and pids now something else.
        seen = seen.filter { pid, s in path[pid] == s.path && start(pid) == s.start }
        for (name, roots) in desks {
            var stack = roots.flatMap { kids[$0] ?? [] }, visited: Set<Int32> = []
            while let p = stack.popLast() {
                guard visited.insert(p).inserted else { continue }
                stack += kids[p] ?? []
                guard seen[p] == nil, let pp = path[p], let t = start(p) else { continue }
                seen[p] = Seen(desk: name, path: pp, start: t)
            }
        }
    }

    /// Processes a desk started that are no longer in any desk's tree, with
    /// the desk that started them: the top of each such branch only (its
    /// children go with it).
    public func adrift(_ procs: [MacMemory.Proc], desks: [String: [Int32]]) -> [Int32: String] {
        var kids: [Int32: [Int32]] = [:]
        var parent: [Int32: Int32] = [:]
        for p in procs { kids[p.ppid, default: []].append(p.pid); parent[p.pid] = p.ppid }
        var inTree: Set<Int32> = []
        var stack = desks.values.flatMap { $0 }
        while let p = stack.popLast() {
            guard inTree.insert(p).inserted else { continue }
            stack += kids[p] ?? []
        }
        var out: [Int32: String] = [:]
        for (pid, s) in seen where parent[pid] != nil && !inTree.contains(pid) {
            // The top of the branch: its parent isn't a leftover too.
            if let pp = parent[pid], seen[pp] != nil, !inTree.contains(pp) { continue }
            out[pid] = s.desk
        }
        return out
    }
}

/// What Coldfall may do by itself when memory runs out, when Settings allows it.
public enum MemoryHeal {
    /// How long the Mac must stay critical before Coldfall acts: a passing
    /// spike (a build, a big download) isn't a reason to put desks away.
    public static let after: TimeInterval = 180
    /// Idle long enough to sleep for memory: much shorter than the idle
    /// timer in Settings, since the Mac needs it now.
    public static let idle: TimeInterval = 300
    /// Between one step and the next, so each has time to free its memory
    /// before the next is weighed.
    public static let between: TimeInterval = 60

    /// Whether to act now: critical since `since`, and the last step (if
    /// any) long enough ago.
    public static func due(level: MacMemory.Level, criticalSince since: Date?, lastStep: Date?, now: Date) -> Bool {
        guard level == .critical, let since, now.timeIntervalSince(since) >= after else { return false }
        return lastStep.map { now.timeIntervalSince($0) >= between } ?? true
    }

    /// The next step, one at a time and biggest first: a stopped desk's
    /// leftovers before a desk's sleep (nobody is using them), then the
    /// biggest desk that may sleep. `sleepable`: desks Hibernate says are done
    /// and idle `idle` seconds; `leftoversOn`/`sleepOn`: the two switches.
    public enum Step: Equatable { case endLeftovers(desk: String), sleep(desk: String) }
    public static func next(owners: [MacMemory.Owner], sleepable: Set<String>,
                            leftoversOn: Bool, sleepOn: Bool) -> Step? {
        if leftoversOn, let o = owners.first(where: { $0.isDesk && $0.leftBehind && $0.kb >= 50 * 1024 }) {
            return .endLeftovers(desk: o.name)
        }
        if sleepOn, let o = owners.first(where: { $0.isDesk && !$0.leftBehind && sleepable.contains($0.name) }) {
            return .sleep(desk: o.name)
        }
        return nil
    }
}
