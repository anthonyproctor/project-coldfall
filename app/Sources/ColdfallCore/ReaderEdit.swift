import Foundation

/// Editing a file in the reader: small changes by hand, beside the agents.
///
/// The reader was read-only on purpose ("agents write, you read"). Editing
/// is a step aside from that, so it is careful in the places that matter:
/// - Only text it can write back exactly as it read it: UTF-8, no NUL bytes,
///   not too big, no line too long to lay out. Anything else says why and
///   offers Open in Editor.
/// - While you edit, the file isn't refreshed under you. Saving checks the
///   file on disk against what it was when you started: if a desk changed it
///   meanwhile, nothing is overwritten without asking.
public enum ReaderEdit {
    /// Bigger than this goes to a real editor.
    public static let maxBytes = 1_000_000
    /// A line longer than this (minified data) goes to a real editor too.
    public static let maxLine = 10_000

    /// Nil when the file can be edited here, else why not.
    public static func refusal(_ data: Data) -> String? {
        if data.count > maxBytes { return "It's over \(maxBytes / 1_000_000) MB: too big to edit here." }
        if data.prefix(8000).contains(0) { return "It isn't text." }
        guard let s = String(data: data, encoding: .utf8) else {
            return "It isn't UTF-8 text, so saving here could change it."
        }
        var run = 0
        for u in s.utf8 {
            if u == 0x0A { run = 0; continue }
            run += 1
            if run > maxLine { return "It has a line over \(maxLine) characters: too long to edit here." }
        }
        return nil
    }

    public enum Save: Equatable {
        /// Write these bytes.
        case write(Data)
        /// Nothing to write: the file already holds exactly this.
        case unchanged
        /// The file changed on disk since editing started.
        case changedOnDisk
        /// The file is gone since editing started.
        case gone
    }

    /// What saving should do. `base`: the file when editing started.
    /// `disk`: the file now (nil if it's gone). `mine`: the editor's text.
    public static func save(base: Data, disk: Data?, mine: String) -> Save {
        let bytes = Data(mine.utf8)
        guard let disk else { return .gone }
        if disk == bytes { return .unchanged }
        if disk != base { return .changedOnDisk }
        return .write(bytes)
    }

    /// Whether the editor's text differs from what it started with.
    public static func dirty(base: Data, mine: String) -> Bool { Data(mine.utf8) != base }

    // MARK: - indentation, as Python needs it

    /// What Tab inserts: a tab in a file indented with tabs, else four
    /// spaces (Python's own style, and what a file with no indentation gets).
    public static func indentUnit(_ text: String) -> String {
        var tabs = 0, spaces = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).prefix(2000) {
            if line.hasPrefix("\t") { tabs += 1 } else if line.hasPrefix(" ") { spaces += 1 }
        }
        return tabs > spaces ? "\t" : "    "
    }

    /// What follows a new line typed at the end of `line`: the same
    /// indentation, one step more after a line that opens a block (Python's
    /// `:`, or a brace or bracket left open, in any language).
    public static func newlineIndent(after line: String, unit: String) -> String {
        let lead = String(line.prefix { $0 == " " || $0 == "\t" })
        // What the line ends with, a trailing comment left out.
        var code = line
        if code.trimmingCharacters(in: .whitespaces).hasPrefix("#") { code = "" }
        else if let hash = code.range(of: " #") { code = String(code[..<hash.lowerBound]) }
        let end = code.trimmingCharacters(in: .whitespaces).last
        return lead + (end == ":" || end == "{" || end == "[" || end == "(" ? unit : "")
    }

    // MARK: - a new file

    /// The file a typed name makes in `folder`: a name or a path inside it
    /// (`orbit.py`, `src/orbit.py`), never outside it, never over a file.
    public static func newFile(_ name: String, in folder: String,
                               exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) })
        -> (path: String?, problem: String?) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return (nil, "Give it a name, like orbit.py.") }
        let inside = "Name it inside the folder, like orbit.py or src/orbit.py."
        guard !n.hasPrefix("/"), !n.hasPrefix("~") else { return (nil, inside) }
        let parts = n.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return (nil, inside) }
        let path = (folder as NSString).appendingPathComponent(n)
        guard !exists(path) else { return (nil, "\(n) is already there.") }
        return (path, nil)
    }

    /// File endings worth suggesting as a new file's name.
    static let codeEndings = ["py", "js", "ts", "tsx", "jsx", "swift", "rs", "go", "rb", "java", "kt", "c", "h", "cpp",
                              "sh", "md", "txt", "json", "toml", "yaml", "yml", "html", "css", "csv", "sql", "ipynb"]

    /// A name for New File, from what the desks said lately (newest text
    /// first): the most recent file name mentioned that isn't in the folder
    /// yet. `orbit.py` from "now create orbit.py". Nil when there is none.
    public static func suggestedName(from texts: [String], exists: (String) -> Bool) -> String? {
        let ends = codeEndings.joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: "(?<![\\w/.~-])((?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\\.(?:\(ends)))(?![\\w/])") else { return nil }
        for text in texts {
            let ns = text as NSString
            let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in found.reversed() {
                let name = ns.substring(with: m.range(at: 1))
                if newFile(name, in: "/", exists: { _ in false }).path != nil, !exists(name) { return name }
            }
        }
        return nil
    }

    /// Editors to open a file in, by bundle id, in order. Never the file's
    /// default application: for a .py file that is Python Launcher, which
    /// runs the script instead of opening it.
    public static let editors: [(id: String, name: String)] = [
        ("com.microsoft.VSCode", "VS Code"),
        ("com.todesktop.230313mzl4w4u92", "Cursor"),
        ("dev.zed.Zed", "Zed"),
        ("com.sublimetext.4", "Sublime Text"),
        ("com.barebones.bbedit", "BBEdit"),
        ("com.apple.dt.Xcode", "Xcode"),
        ("com.apple.TextEdit", "TextEdit"),
    ]

    /// The first editor installed. `installed` says whether a bundle id has an app.
    public static func editor(installed: (String) -> Bool) -> (id: String, name: String)? {
        editors.first { installed($0.id) }
    }
}
