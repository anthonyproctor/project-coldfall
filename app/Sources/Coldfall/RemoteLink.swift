import Foundation
import ColdfallCore

/// Coldfall's connection to the machines remote desks run on (see
/// RemoteHelper): one long-lived ssh per host following its signals.log, and
/// a transcript mirror refreshed once a minute. Nothing here touches the
/// main thread except `drain`, which the activity tick calls.
final class RemoteLink {
    private let lock = NSLock()
    private var pending: [(host: String, signal: DoneSignal.Signal)] = []
    private var followers: [String: Process] = [:]
    private var lastStart: [String: Date] = [:]
    /// Each host's home folder, asked once (the mirror needs absolute paths).
    private(set) var homes: [String: String] = [:]
    private var mirroring = false
    private var lastMirror = Date.distantPast

    /// Signals that arrived since the last call.
    func drain() -> [(host: String, signal: DoneSignal.Signal)] {
        lock.lock(); defer { lock.unlock() }
        let out = pending; pending = []
        return out
    }

    func home(_ host: String) -> String? { lock.lock(); defer { lock.unlock() }; return homes[host] }

    /// Keep one follower per host in `hosts` that answers; end the others.
    /// A follower that ends is started again here, at most once a minute.
    func keep(_ hosts: [String: Bool]) {
        lock.lock()
        let gone = followers.filter { hosts[$0.key] != true || !$0.value.isRunning }
        for (h, p) in gone { if p.isRunning { p.terminate() }; followers[h] = nil }
        var start: [String] = []
        for (h, up) in hosts where up && followers[h] == nil {
            if let t = lastStart[h], Date().timeIntervalSince(t) < 60 { continue }
            lastStart[h] = Date()
            start.append(h)
        }
        lock.unlock()
        for h in start { follow(h) }
    }

    private func follow(_ host: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: RemoteHelper.ssh)
        p.arguments = RemoteHelper.followArgs(host: host)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        var lines = RemoteHelper.Lines()
        out.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let d = fh.availableData
            if d.isEmpty { fh.readabilityHandler = nil; return }
            let sigs = lines.add(d).compactMap { DoneSignal.parse(Substring($0)) }
            guard !sigs.isEmpty, let self else { return }
            self.lock.lock(); self.pending += sigs.map { (host, $0) }; self.lock.unlock()
        }
        do { try p.run() } catch { out.fileHandleForReading.readabilityHandler = nil; return }
        lock.lock(); followers[host] = p; lock.unlock()
        // Its home folder, once, for the mirror.
        if home(host) == nil {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let r = RemoteHelper.run(RemoteHelper.batch + [host, #"printf '%s' "$HOME""#], nil)
                if r.status == 0, let h = String(data: r.out, encoding: .utf8), h.hasPrefix("/") {
                    self?.lock.lock(); self?.homes[host] = h; self?.lock.unlock()
                }
            }
        }
    }

    /// Copy what grew in each host's transcripts for `folders` (host → the
    /// remote Claude desks' working folders), once a minute, one run at a time.
    func mirror(_ folders: [String: [String]]) {
        lock.lock()
        guard !mirroring, Date().timeIntervalSince(lastMirror) >= 60 else { lock.unlock(); return }
        let jobs = folders.compactMap { h, f -> (String, String, [String])? in homes[h].map { (h, $0, f) } }
        guard !jobs.isEmpty else { lock.unlock(); return }
        mirroring = true; lastMirror = Date()
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            for (host, home, f) in jobs {
                let dest = RemoteHelper.mirrorRoot(host: host)
                try? FileManager.default.createDirectory(atPath: dest, withIntermediateDirectories: true)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: RemoteHelper.rsync)
                p.arguments = RemoteHelper.mirrorArgs(host: host, home: home, folders: f, dest: dest)
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                p.standardInput = FileHandle.nullDevice
                if (try? p.run()) != nil { p.waitUntilExit() }
            }
            self?.lock.lock(); self?.mirroring = false; self?.lock.unlock()
        }
    }

    /// End every follower (Coldfall quitting).
    func stop() {
        lock.lock(); let all = followers.values; followers = [:]; lock.unlock()
        for p in all where p.isRunning { p.terminate() }
    }
}
