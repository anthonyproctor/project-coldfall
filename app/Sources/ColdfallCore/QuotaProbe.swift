import Foundation

/// Asks Antigravity and Codex how much of their quota is left, for the meter.
///
/// Neither costs a token. `agy usage --json` (agy 1.5.22 and later) prints a
/// table of each model group's weekly and five-hour limits, as percentages
/// remaining. Codex stopped writing quota into its session logs around
/// 2026-11-14 (0.17x moved them to a database), which left its meter empty
/// without a word; its app-server answers `account/rateLimits/read` instead,
/// the same reading its own status line uses. That one can be a 30-day window
/// on the free plan, so the long window carries its name (`weekLabel`).
///
/// Each answer is saved as `limits/<vendor>.json`, the file the meter already
/// reads (see Limits). The app asks every ten minutes at most, never twice at
/// once, and only for a CLI that is installed.
public enum QuotaProbe {

    // MARK: Antigravity

    /// `agy usage --json`: {"status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t100%\t<ISO>\n…"}.
    /// Several groups are each their own limit; the one with least left is
    /// the one that stops you, so each window takes the most used.
    public static func antigravity(json: Data, now: Date = Date()) -> VendorLimits? {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              (o["status"] as? String) == "SUCCESS", let text = o["response"] as? String else { return nil }
        var v = VendorLimits(vendor: "antigravity", at: now.timeIntervalSince1970)
        var seen = false
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count >= 4, f[2].hasSuffix("%"), let left = Double(f[2].dropLast()) else { continue }
            let used = max(0, min(100, 100 - left))
            let reset = Usage.iso(f[3])?.timeIntervalSince1970
            let what = f[1].lowercased()
            if what.contains("week") {
                if used >= (v.weekPct ?? -1) { v.weekPct = used; v.weekResetsAt = reset }
                seen = true
            } else if what.contains("five hour") || what.contains("5 hour") || what.contains("5-hour") {
                if used >= (v.fiveHourPct ?? -1) { v.fiveHourPct = used; v.fiveHourResetsAt = reset }
                seen = true
            }
        }
        return seen ? v : nil
    }

    // MARK: Codex

    /// What to write to `codex app-server` on standard input, one JSON-RPC
    /// message a line. The answer to id 2 is the one wanted.
    public static let codexRequest =
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"coldfall","version":"1"}}}"# + "\n"
        + #"{"jsonrpc":"2.0","method":"initialized"}"# + "\n"
        + #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}"# + "\n"

    /// The answer, if `line` is the app-server's reply to the request.
    public static func codex(line: Data, now: Date = Date()) -> VendorLimits? {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              (o["id"] as? NSNumber)?.intValue == 2,
              let r = o["result"] as? [String: Any],
              let rl = r["rateLimits"] as? [String: Any] else { return nil }
        var v = VendorLimits(vendor: "codex", at: now.timeIntervalSince1970)
        v.planType = rl["planType"] as? String
        var seen = false
        for key in ["primary", "secondary"] {
            guard let w = rl[key] as? [String: Any],
                  let mins = (w["windowDurationMins"] as? NSNumber)?.intValue,
                  let pct = (w["usedPercent"] as? NSNumber)?.doubleValue else { continue }
            place(&v, minutes: mins, pct: pct, reset: (w["resetsAt"] as? NSNumber)?.doubleValue)
            seen = true
        }
        return seen ? v : nil
    }

    /// A window, by its length: five hours, a week, or longer (named).
    static func place(_ v: inout VendorLimits, minutes: Int, pct: Double, reset: Double?) {
        if minutes < 24 * 60 {
            v.fiveHourPct = pct; v.fiveHourResetsAt = reset
        } else {
            v.weekPct = pct; v.weekResetsAt = reset
            v.weekLabel = windowName(minutes: minutes)
        }
    }

    /// Nil for a week, which is what the meter says by default.
    public static func windowName(minutes: Int) -> String? {
        let days = Int((Double(minutes) / 1440).rounded())
        return days == 7 ? nil : "\(days)-day"
    }

    // MARK: running them

    /// Ask every installed CLI and save what each said. Blocking: call it off
    /// the main thread. Returns the vendors that answered.
    @discardableResult
    public static func refresh(dir: String = Limits.dir, timeout: TimeInterval = 20) -> [String] {
        var got: [VendorLimits] = []
        if let agy = DeskConfig.which("agy"),
           let out = run(agy, ["usage", "--json"], timeout: timeout, until: nil),
           let v = antigravity(json: out) { got.append(v) }
        if let bin = DeskConfig.which("codex"),
           let out = run(bin, ["app-server"], input: codexRequest, timeout: timeout,
                         until: { codex(line: $0) != nil }),
           let v = codex(line: out) { got.append(v) }
        for v in got { save(v, dir: dir) }
        return got.map(\.vendor)
    }

    public static func save(_ v: VendorLimits, dir: String = Limits.dir) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent("\(v.vendor).json")), options: .atomic)
    }

    /// Run a program and return its output, or with `until`, the first line
    /// that satisfies it (and then end the program). Nil on a timeout or a
    /// failure. PATH gains the program's own folder and the login shell's,
    /// since a CLI started from an app may need its runtime (node) beside it.
    public static func run(_ path: String, _ args: [String], input: String? = nil,
                    timeout: TimeInterval, until: ((Data) -> Bool)?) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        let dirs = [(path as NSString).deletingLastPathComponent, env["PATH"] ?? "/usr/bin:/bin"] + DeskConfig.loginShellPath
        env["PATH"] = dirs.joined(separator: ":")
        p.environment = env
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = inp
        let lock = NSLock()
        var buf = Data(), found: Data?
        let done = DispatchSemaphore(value: 0), exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        // A program that has already gone must cost an error here, not a
        // SIGPIPE: that would end Coldfall itself.
        _ = fcntl(inp.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        out.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            lock.lock(); defer { lock.unlock() }
            if chunk.isEmpty { h.readabilityHandler = nil; done.signal(); return }
            buf.append(chunk)
            guard let until, found == nil else { return }
            while let nl = buf.firstIndex(of: 0x0A) {
                let line = buf[buf.startIndex..<nl]
                buf.removeSubrange(buf.startIndex...nl)
                if until(Data(line)) { found = Data(line); done.signal(); return }
            }
        }
        do { try p.run() } catch { out.fileHandleForReading.readabilityHandler = nil; return nil }
        if let input { try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        // An app-server waits for more; a one-shot command needs no input.
        if until == nil { try? inp.fileHandleForWriting.close() }
        // Finished when its output ends, or when a one-shot command exits:
        // something it started can keep the output open long after that.
        let deadline = Date().addingTimeInterval(timeout)
        var ended = false, gone = false
        while !ended, Date() < deadline {
            ended = done.wait(timeout: .now() + 0.1) == .success
            if !ended, until == nil, exited.wait(timeout: .now()) == .success {
                gone = true
                _ = done.wait(timeout: .now() + 0.3)     // what it wrote last
                ended = true
            }
        }
        out.fileHandleForReading.readabilityHandler = nil
        try? inp.fileHandleForWriting.close()
        // A one-shot command that closed its output is about to exit by itself.
        if !gone, until == nil, ended { gone = exited.wait(timeout: .now() + 2) == .success }
        // Asked to stop, then made to: one that ignores the asking would
        // otherwise hold this thread, and every later reading, for good.
        if !gone {
            p.terminate()
            if exited.wait(timeout: .now() + 2) != .success {
                kill(p.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 2)
            }
        }
        lock.lock(); defer { lock.unlock() }
        if until != nil { return found }
        guard ended, gone, !p.isRunning else { return nil }
        return p.terminationStatus == 0 ? buf : nil
    }
}

/// One window of a vendor's quota as a card shows it: "Weekly",
/// "Resets Fri 4:00 PM", 49% used, and how worried to look.
public struct QuotaRow: Equatable {
    public enum Level: Equatable { case fine, warm, hot }
    public let label: String
    public let resets: String?
    public let pct: Double
    public var level: Level { pct >= 85 ? .hot : (pct >= 60 ? .warm : .fine) }
    public var used: String { String(format: "%.0f%% used", pct) }
    public init(label: String, resets: String?, pct: Double) { self.label = label; self.resets = resets; self.pct = pct }
}

extension VendorLimits {
    /// The vendor's name as a card heads it.
    public var title: String {
        switch vendor {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "antigravity": return "Antigravity"
        case "copilot": return "Copilot"
        default: return vendor.prefix(1).uppercased() + vendor.dropFirst()
        }
    }

    /// The live windows, shortest first: five hours, then the long one.
    /// A reset more than a week off is a date; within a day, hours and minutes.
    public func rows(now: Date = Date(), calendar: Calendar = .current, locale: Locale = Locale(identifier: "en_US")) -> [QuotaRow] {
        func reset(_ r: Double?) -> String? {
            guard let r else { return nil }
            let left = r - now.timeIntervalSince1970
            if left < 86_400 {
                let m = Int(max(0, left) / 60)
                return m < 60 ? "Resets in \(m)m" : "Resets in \(m / 60)h \(String(format: "%02d", m % 60))m"
            }
            let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
            f.dateFormat = left > 6.5 * 86_400 ? "MMM d" : "EEE h:mm a"
            return "Resets " + f.string(from: Date(timeIntervalSince1970: r))
        }
        var out: [QuotaRow] = []
        if let h = liveFiveHourPct { out.append(QuotaRow(label: "5-hour limit", resets: reset(fiveHourResetsAt), pct: h)) }
        if let w = liveWeekPct {
            out.append(QuotaRow(label: weekLabel.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Weekly",
                                resets: reset(weekResetsAt), pct: w))
        }
        return out
    }

    /// The line beside the vendor's name: the plan, and how old the reading is.
    public var byline: String {
        let age = Int(age)
        let when = age < 90 ? "just now" : (age < 3600 ? "\(age / 60)m ago" : "\(age / 3600)h ago")
        return [planType, when].compactMap { $0 }.joined(separator: " · ")
    }
}
