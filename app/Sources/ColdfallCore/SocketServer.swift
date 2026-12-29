import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The phone page's HTTP listener, in plain sockets, so the same code serves
/// on a Mac and on Linux (the mini PC's `coldfall-hub`). The Mac app keeps its
/// Network-framework listener; what a request gets back is the core's either
/// way (`Inbox.parse` and a handler, usually `Inbox.respond`).
///
/// One thread accepts; each connection is read on a concurrent queue, with a
/// 15-second limit to finish its request and at most `maxOpen` at once (past
/// that a new connection is closed straight away), as the Mac listener does.
public final class SocketServer {
    public typealias Handler = (Inbox.Request) -> Inbox.Response

    public let address: String
    public private(set) var port: UInt16
    public var maxOpen = 32
    public var timeout: TimeInterval = 15

    private var fd: Int32 = -1
    private let handler: Handler
    private let lock = NSLock()
    private var open = 0
    private var stopped = false
    private let work = DispatchQueue(label: "coldfall.socketserver", attributes: .concurrent)

    /// `port` 0 picks a free one (read `port` after `start`).
    public init(address: String, port: UInt16, handler: @escaping Handler) {
        self.address = address; self.port = port; self.handler = handler
    }

    /// Bind and start accepting. False when the address or port can't be had.
    @discardableResult
    public func start() -> Bool {
        #if canImport(Glibc)
        let s = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let s = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard s >= 0 else { return false }
        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in()
        #if canImport(Darwin)
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        guard inet_pton(AF_INET, address, &a.sin_addr) == 1 else { close(s); return false }
        let bound = withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(s, 64) == 0 else { close(s); return false }
        if port == 0 {
            var got = sockaddr_in(), len = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &got) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &len) }
            }
            port = UInt16(bigEndian: got.sin_port)
        }
        fd = s
        let t = Thread { [weak self] in self?.acceptLoop(s) }
        t.name = "coldfall.socketserver.accept"
        t.start()
        return true
    }

    public func stop() {
        lock.lock(); stopped = true; let s = fd; fd = -1; lock.unlock()
        if s >= 0 { shutdown(s, Int32(SHUT_RDWR)); close(s) }
    }

    private func acceptLoop(_ s: Int32) {
        while true {
            let c = accept(s, nil, nil)
            if c < 0 {
                lock.lock(); let done = stopped; lock.unlock()
                if done { return }
                // A caller that hung up first, or no room for a moment: the address
                // must not go quiet for good over it.
                if errno == EBADF || errno == EINVAL { return }
                if errno != EINTR { usleep(50_000) }
                continue
            }
            lock.lock()
            let full = open >= maxOpen
            if !full { open += 1 }
            lock.unlock()
            if full { close(c); continue }
            work.async { [weak self] in
                self?.serve(c)
                self?.lock.lock(); self?.open -= 1; self?.lock.unlock()
            }
        }
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { return }
            var tv = timeval(tv_sec: Int(left), tv_usec: Int32((left - floor(left)) * 1_000_000))
            setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            let n = recv(c, &chunk, chunk.count, 0)
            if n > 0 { buffer.append(chunk, count: n) }
            switch Inbox.parse(buffer) {
            case .incomplete:
                if n <= 0 { return }   // closed, or the time ran out
            case .request(let r):
                write(c, handler(r).serialize()); return
            case .bad:
                write(c, Inbox.Response.text("Bad request.", status: 400).serialize()); return
            }
        }
    }

    private func write(_ c: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            guard var p = raw.baseAddress else { return }
            var left = raw.count
            while left > 0 {
                #if canImport(Glibc)
                let n = send(c, p, left, Int32(MSG_NOSIGNAL))
                #else
                let n = send(c, p, left, 0)
                #endif
                if n <= 0 { return }
                p += n; left -= n
            }
        }
    }
}
