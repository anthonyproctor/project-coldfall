import Foundation

/// How the Mac's memory is holding up, and who is using it.
///
/// On 2026-11-30 Chrome took seconds to close a tab. Chrome wasn't the cause:
/// swap was 14.8 of 15.4 GB, with an Android emulator and Android Studio
/// under one desk and headless Chromium under another. Activity Monitor
/// shows Chrome as dozens of helpers and can't say which desk started what;
/// this can. Everything here reads without admin rights: sysctl, the host's
/// VM statistics and one `ps` table.
public enum MacMemory {

    // MARK: - the Mac as a whole

    public struct Stats: Equatable {
        public var swapUsed: UInt64, swapTotal: UInt64
        /// What `memory_pressure` reports as "free percentage" (kern.memorystatus_level).
        public var freePercent: Int
        /// Memory held compressed by the compressor.
        public var compressed: UInt64
        public var physical: UInt64
        public init(swapUsed: UInt64, swapTotal: UInt64, freePercent: Int, compressed: UInt64, physical: UInt64) {
            self.swapUsed = swapUsed; self.swapTotal = swapTotal; self.freePercent = freePercent
            self.compressed = compressed; self.physical = physical
        }
    }

    public enum Level: Int, Comparable {
        case fine, tight, critical
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    /// macOS grows swap as it needs it, so a full swap file is the sign it is
    /// about to run out; free memory under 15% is the other.
    public static func level(_ s: Stats) -> Level {
        let swapShare = s.swapTotal >= 1 << 30 ? Double(s.swapUsed) / Double(s.swapTotal) : 0
        if s.freePercent < 15 || swapShare >= 0.9 { return .critical }
        if s.freePercent < 30 || swapShare >= 0.6 { return .tight }
        return .fine
    }

    public static func read() -> Stats? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
        var level: Int32 = 0
        size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 else { return nil }
        var mem: UInt64 = 0
        size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &mem, &size, nil, 0)
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let compressed = kr == KERN_SUCCESS ? UInt64(vm.compressor_page_count) * UInt64(vm_kernel_page_size) : 0
        return Stats(swapUsed: swap.xsu_used, swapTotal: swap.xsu_total, freePercent: Int(level),
                     compressed: compressed, physical: mem)
    }

    // MARK: - who is using it

    public struct Proc: Equatable {
        public let pid: Int32, ppid: Int32, rssKB: Int, cpu: Double, path: String
        public init(pid: Int32, ppid: Int32, rssKB: Int, cpu: Double, path: String) {
            self.pid = pid; self.ppid = ppid; self.rssKB = rssKB; self.cpu = cpu; self.path = path
        }
    }

    public static let psArguments = ["-axo", "pid=,ppid=,rss=,%cpu=,comm="]

    /// Parse `ps -axo pid=,ppid=,rss=,%cpu=,comm=`. The program's path is the
    /// rest of the line, spaces and all ("Google Chrome Helper (Renderer)").
    public static func parse(_ text: String) -> [Proc] {
        text.split(separator: "\n").compactMap { line in
            var rest = Substring(line)
            var f: [Substring] = []
            for _ in 0..<4 {
                rest = rest.drop(while: { $0 == " " || $0 == "\t" })
                guard let end = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return nil }
                f.append(rest[..<end]); rest = rest[end...]
            }
            let path = rest.trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty, let p = Int32(f[0]), let pp = Int32(f[1]), let r = Int(f[2]),
                  let c = Double(f[3].replacingOccurrences(of: ",", with: ".")) else { return nil }
            return Proc(pid: p, ppid: pp, rssKB: r, cpu: c, path: path)
        }
    }

    public static func readProcesses() -> [Proc] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = psArguments
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// The app a program belongs to: the outermost ".app" in its path, so
    /// every Chrome helper counts as "Google Chrome"; else the program's name.
    public static func appName(_ path: String) -> String {
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return String(parts.last ?? Substring(path))
    }

    /// A desk, or an app, with what it holds.
    public struct Owner: Equatable {
        public let name: String
        public let isDesk: Bool
        public let kb: Int
        public let cpu: Double
        public let processes: Int
        /// The biggest programs inside it, by name, biggest first ("qemu-system-aarch64", "java").
        public let biggest: [String]
        /// A desk that has stopped, but left programs running (see Leftovers).
        public var leftBehind: Bool = false
        public init(name: String, isDesk: Bool, kb: Int, cpu: Double, processes: Int, biggest: [String], leftBehind: Bool = false) {
            self.name = name; self.isDesk = isDesk; self.kb = kb; self.cpu = cpu; self.processes = processes; self.biggest = biggest
            self.leftBehind = leftBehind
        }
    }

    /// Every process counted once: under the desk whose process tree it is
    /// in (`desks`: each desk's root pids), otherwise under its app. Biggest
    /// first.
    /// `adopted`: programs a desk started that have since left its tree
    /// (Leftovers), counted under that desk, and their children with them.
    public static func owners(_ procs: [Proc], desks: [String: [Int32]], adopted: [Int32: String] = [:]) -> [Owner] {
        var kids: [Int32: [Int32]] = [:]
        for p in procs { kids[p.ppid, default: []].append(p.pid) }
        var deskOf: [Int32: String] = [:]
        var roots = desks
        for (pid, d) in adopted { roots[d, default: []].append(pid) }
        for name in roots.keys.sorted() {
            var stack = roots[name] ?? []
            while let p = stack.popLast() {
                guard p > 0, deskOf[p] == nil else { continue }
                deskOf[p] = name
                stack += kids[p] ?? []
            }
        }
        struct Acc { var kb = 0, cpu = 0.0, n = 0, by: [String: Int] = [:] }
        var acc: [String: Acc] = [:], isDesk: [String: Bool] = [:]
        for p in procs {
            let key: String, desk: Bool
            if let d = deskOf[p.pid] { key = "desk " + d; desk = true } else { key = "app " + appName(p.path); desk = false }
            isDesk[key] = desk
            var a = acc[key] ?? Acc()
            a.kb += p.rssKB; a.cpu += p.cpu; a.n += 1
            a.by[(p.path as NSString).lastPathComponent, default: 0] += p.rssKB
            acc[key] = a
        }
        return acc.map { key, a -> Owner in
            let name = String(key.drop(while: { $0 != " " }).dropFirst()), desk = isDesk[key] ?? false
            return Owner(name: name, isDesk: desk, kb: a.kb, cpu: a.cpu, processes: a.n,
                         biggest: a.by.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(2).map(\.key),
                         leftBehind: desk && desks[name] == nil)
        }
        .sorted { $0.kb != $1.kb ? $0.kb > $1.kb : $0.name < $1.name }
    }

    // MARK: - what can be ended

    static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "tcsh", "csh", "-zsh", "-bash", "-sh", "login"]
    static func isShell(_ path: String) -> Bool { shells.contains((path as NSString).lastPathComponent) }
    public static func isShellPath(_ path: String) -> Bool { isShell(path) }

    /// A desk's agent: the first program below the desk's root that is
    /// neither a shell nor coldfall-holder (holder, then login shell, then
    /// claude). Nil for a desk that is only a shell.
    public static func agent(root: Int32, in procs: [Proc]) -> Int32? {
        var kids: [Int32: [Proc]] = [:]
        for p in procs { kids[p.ppid, default: []].append(p) }
        var queue = [root], seen: Set<Int32> = []
        while !queue.isEmpty {
            let p = queue.removeFirst()
            guard seen.insert(p).inserted else { continue }
            for c in (kids[p] ?? []).sorted(by: { $0.pid < $1.pid }) {
                let name = (c.path as NSString).lastPathComponent
                if isShell(c.path) || name == "coldfall-holder" { queue.append(c.pid) } else { return c.pid }
            }
        }
        return nil
    }

    /// What "Stop what it started" ends: each program the agent ran through
    /// its shell tool (a shell under the agent, and everything under that),
    /// as the shells' pids. The agent itself and its MCP servers (started
    /// directly, not through a shell) are spared, so the conversation and
    /// its tools carry on.
    public static func started(roots: [Int32], in procs: [Proc]) -> [Int32] {
        roots.flatMap { root -> [Int32] in
            guard let a = agent(root: root, in: procs) else { return [] }
            return procs.filter { $0.ppid == a && isShell($0.path) }.map(\.pid).sorted()
        }
    }

    // MARK: - words

    public static func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / Double(1 << 30))
    }

    /// The meter's line: "Mac 33% free · swap 14.8 of 15.4 GB · Chrome 2.1 GB".
    /// Swap only once some is used, Chrome only while it runs.
    public static func line(_ s: Stats, chromeKB: Int?) -> String {
        var parts = ["Mac \(s.freePercent)% free"]
        if s.swapUsed >= 100 << 20 { parts.append("swap \(gb(s.swapUsed)) of \(gb(s.swapTotal)) GB") }
        if let k = chromeKB, let l = ProcessTree.label(kb: k) { parts.append("Chrome " + l) }
        return parts.joined(separator: " · ")
    }

    /// For Needs You and the phone, when it's critical: who to look at first.
    public static func warning(_ s: Stats, top: Owner?) -> String {
        var w = "The Mac is almost out of memory (\(s.freePercent)% free, swap \(gb(s.swapUsed)) of \(gb(s.swapTotal)) GB)."
        if let t = top, let l = ProcessTree.label(kb: t.kb) {
            w += t.isDesk ? " The desk \(t.name) is using \(l)." : " \(t.name) is using \(l)."
        }
        return w
    }

    /// Made-up readings for snapshots and the demo, shaped like 2026-11-30's.
    public static let demoStats = Stats(swapUsed: 15_155 << 20, swapTotal: 15_770 << 20, freePercent: 33,
                                        compressed: 3_400 << 20, physical: 16 << 30)
    public static let demoOwners: [Owner] = [
        Owner(name: "ideas", isDesk: true, kb: 6_300_000, cpu: 112, processes: 14, biggest: ["qemu-system-aarch64", "java"]),
        Owner(name: "Google Chrome", isDesk: false, kb: 2_200_000, cpu: 9, processes: 36, biggest: ["Google Chrome Helper (Renderer)", "Google Chrome"]),
        Owner(name: "halcyon", isDesk: true, kb: 1_450_000, cpu: 181, processes: 13, biggest: ["chrome-headless-shell", "node"]),
        Owner(name: "hub", isDesk: true, kb: 960_000, cpu: 4, processes: 6, biggest: ["claude", "node"]),
        Owner(name: "Project Coldfall", isDesk: false, kb: 610_000, cpu: 3, processes: 11, biggest: ["Coldfall", "coldfall-holder"]),
        Owner(name: "Google Drive", isDesk: false, kb: 540_000, cpu: 1, processes: 4, biggest: ["Google Drive", "crashpad_handler"]),
        Owner(name: "golf", isDesk: true, kb: 310_000, cpu: 0, processes: 3, biggest: ["claude", "zsh"]),
        Owner(name: "WindowServer", isDesk: false, kb: 280_000, cpu: 6, processes: 1, biggest: ["WindowServer"]),
    ]
}
