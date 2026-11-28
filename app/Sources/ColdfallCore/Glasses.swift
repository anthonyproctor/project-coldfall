import Foundation

/// Hands-free sending from smart glasses, through the phone page (see Inbox).
///
/// A phone with Face ID set up starts a session: one Face ID scan gives a
/// one-time code, good for 60 seconds, which the glasses' app (another web
/// view on the phone, with its own cookies) redeems for a session cookie. That
/// cookie can do one thing: send text to a desk marked `glasses = true` in
/// desks.toml, which a desk stopped on a question refuses as any send does.
/// It can't press keys (so it never answers a question or a permission
/// prompt), start, stop, interrupt or attach a photo. A session lasts an hour
/// at most, ends from the phone page or the glasses, and every send is a line
/// in `glasses.log` (when, which desk, how long; never the words).
public enum Glasses {
    public static let sessionSeconds: TimeInterval = 3600
    public static let codeSeconds: TimeInterval = 60
    public static let cookieName = "cf_glasses"
    /// Codes are short enough to type: no 0/O, 1/I/L.
    public static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    static let lock = NSLock()
    static var codes: [String: Date] = [:]
    static var sessions: [String: Date] = [:]
    static var misses = 0

    static func code() -> String {
        var g = SystemRandomNumberGenerator()
        return String((0..<8).map { _ in alphabet[Int(g.next(upperBound: UInt64(alphabet.count)))] })
    }

    /// A new code. The caller has checked Face ID.
    public static func begin(now: Date = Date()) -> String {
        lock.lock(); defer { lock.unlock() }
        codes = codes.filter { $0.value > now }
        let c = code()
        codes[c] = now.addingTimeInterval(codeSeconds)
        return c
    }

    /// The code for a session, once. Five wrong codes in a row throw away
    /// every code waiting, so guessing one in its minute isn't a way in.
    public static func redeem(_ raw: String, now: Date = Date()) -> String? {
        let c = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        lock.lock(); defer { lock.unlock() }
        guard let until = codes.removeValue(forKey: c), until > now else {
            misses += 1
            if misses >= 5 { codes.removeAll(); misses = 0 }
            return nil
        }
        misses = 0
        sessions = sessions.filter { $0.value > now }
        let id = PhoneKey.random()
        sessions[id] = now.addingTimeInterval(sessionSeconds)
        return id
    }

    /// When this session ends, if it's still going.
    public static func until(_ id: String?, now: Date = Date()) -> Date? {
        guard let id, !id.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let u = sessions[id], u > now else { sessions[id] = nil; return nil }
        return u
    }

    /// The latest any session runs to, for the phone page and Settings.
    public static func anyUntil(now: Date = Date()) -> Date? {
        lock.lock(); defer { lock.unlock() }
        sessions = sessions.filter { $0.value > now }
        return sessions.values.max()
    }

    /// End every session and every code waiting.
    public static func end() {
        lock.lock(); defer { lock.unlock() }
        sessions.removeAll(); codes.removeAll(); misses = 0
    }

    static var logPath: String { (PhoneLog.dir as NSString).appendingPathComponent("glasses.log") }

    /// One line per send: when, which desk, how long, how it went. Never the words.
    public static func log(desk: String, chars: Int, outcome: String, now: Date = Date()) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: PhoneLog.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fm.fileExists(atPath: logPath) { fm.createFile(atPath: logPath, contents: nil, attributes: [.posixPermissions: 0o600]) }
        let f = ISO8601DateFormatter()
        let line = "\(f.string(from: now)) send \(PhoneLog.clean(desk, max: 64)) \(chars) chars \(outcome)\n"
        guard let h = FileHandle(forWritingAtPath: logPath) else { return }
        h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
        // Past 128KB, keep the newer half.
        if let size = (try? fm.attributesOfItem(atPath: logPath))?[.size] as? Int, size > 128 * 1024,
           let d = fm.contents(atPath: logPath) {
            var tail = d.suffix(64 * 1024)
            if let nl = tail.firstIndex(of: UInt8(ascii: "\n")) { tail = tail[tail.index(after: nl)...] }
            try? Data(tail).write(to: URL(fileURLWithPath: logPath), options: .atomic)
        }
    }

    /// The log, newest last.
    public static func readLog() -> [String] {
        (try? String(contentsOfFile: logPath, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
    }
}
