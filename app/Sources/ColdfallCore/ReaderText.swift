import Foundation

/// What the reader shows of a text file, so that no file can freeze the window.
///
/// The reader lays a file out on the main thread. Text with normal lines lays
/// out quickly, even at a couple of megabytes, but one very long line does
/// not: on 2026-12-05 a desk rewrote a 1 MB JSON file that was a single line,
/// the reader opened it as it does any file an agent writes, and laying out
/// that one line held the window for over a minute until Coldfall was forced
/// to quit. So every line is cut to `maxLine` characters, with a marker
/// saying how much was left out, and a file an agent writes that needed
/// cutting isn't opened by itself (it is minified data, not something to
/// read as it's written); clicked in the files list, it shows cut.
public enum ReaderText {
    /// The most of a file read at all, in bytes.
    public static let maxBytes = 2_000_000
    /// The longest line shown, in bytes (about that many characters).
    public static let maxLine = 2_000

    public struct Prepared: Equatable {
        public let text: String
        /// How many lines were cut.
        public let cutLines: Int
        /// Whether the file was longer than `maxBytes`.
        public let truncated: Bool
        /// A line for the top of the view when anything was left out.
        public var note: String? {
            var parts: [String] = []
            if cutLines > 0 { parts.append("\(cutLines == 1 ? "1 line" : "\(cutLines) lines") cut at \(maxLine) characters") }
            if truncated { parts.append("only the first \(maxBytes / 1_000_000) MB shown") }
            return parts.isEmpty ? nil : "Too long to show in full: " + parts.joined(separator: ", ") + "."
        }
    }

    /// The text to show: at most `maxBytes`, each line at most `maxLine`
    /// bytes (never splitting a character), decoded as UTF-8 or else Latin-1.
    /// Nil when it can't be decoded.
    public static func prepare(_ data: Data, maxBytes: Int = maxBytes, maxLine: Int = maxLine) -> Prepared? {
        let truncated = data.count > maxBytes
        var end = min(data.count, maxBytes)
        // Not halfway through a character at the end, either.
        if truncated { while end > 0, data[data.startIndex + end] & 0xC0 == 0x80 { end -= 1 } }
        let bytes = [UInt8](data.prefix(end))
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var cut = 0, start = 0
        func line(_ end: Int) {
            let n = end - start
            if n <= maxLine { out.append(contentsOf: bytes[start..<end]); return }
            // Back off to the start of a character.
            var k = start + maxLine
            while k > start, bytes[k] & 0xC0 == 0x80 { k -= 1 }
            out.append(contentsOf: bytes[start..<k])
            out.append(contentsOf: Array(" … (\(end - k) more characters on this line)".utf8))
            cut += 1
        }
        for i in 0..<bytes.count where bytes[i] == 0x0A {
            line(i); out.append(0x0A); start = i + 1
        }
        line(bytes.count)
        guard let text = String(bytes: out, encoding: .utf8) ?? String(bytes: out, encoding: .isoLatin1) else { return nil }
        return Prepared(text: text, cutLines: cut, truncated: truncated)
    }
}
