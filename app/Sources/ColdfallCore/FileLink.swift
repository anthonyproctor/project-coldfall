import Foundation

/// A file name printed in a desk's terminal, ⌘-clicked to open it in the
/// reader, the way VS Code's terminal links paths: `main.py` from `ls`,
/// `src/app.py:42` from a traceback or a compiler, `~/notes/todo.md`.
/// Only names of files that exist count; anything else is left to the
/// terminal (a URL still opens in the browser).
public enum FileLink {
    public struct Target: Equatable {
        public let path: String
        public let line: Int?
        public init(path: String, line: Int?) { self.path = path; self.line = line }
    }

    /// Characters a path can hold as terminals print them. Spaces end it:
    /// `ls` puts several names on a line.
    static func pathChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || "._-/~+@:,=%#".contains(c)
    }

    /// The run of path characters under column `col` of a screen line, with
    /// what wraps it trimmed: quotes, brackets, a closing full stop or comma.
    public static func token(in line: String, at col: Int) -> String? {
        let chars = Array(line)
        guard col >= 0, col < chars.count, pathChar(chars[col]) else { return nil }
        var a = col, b = col
        while a > 0, pathChar(chars[a - 1]) { a -= 1 }
        while b + 1 < chars.count, pathChar(chars[b + 1]) { b += 1 }
        var t = String(chars[a...b])
        while let l = t.last, ".,:;".contains(l) { t.removeLast() }
        while let f = t.first, ",:".contains(f) { t.removeFirst() }
        return t.isEmpty ? nil : t
    }

    /// `file.py:42` or `file.py:42:7` -> the file and line 42. Python's
    /// `File "x.py", line 42` puts the number elsewhere: the file alone.
    public static func split(_ token: String) -> (path: String, line: Int?) {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return (token, nil) }
        // The first number after the name is the line; a column after it is dropped.
        var i = parts.count - 1
        var numbers: [Int] = []
        while i > 0, let n = Int(parts[i]) { numbers.insert(n, at: 0); i -= 1 }
        guard !numbers.isEmpty else { return (token, nil) }
        return (parts[0...i].joined(separator: ":"), numbers.first.flatMap { $0 > 0 ? $0 : nil })
    }

    /// The file a clicked token names, tried against each folder in turn
    /// (the shell's own folder first, then the desk's). `isFile` says
    /// whether a path is a regular file; folders and missing names are nil.
    public static func resolve(_ token: String, in dirs: [String], home: String,
                               isFile: (String) -> Bool = FileLink.isFile) -> Target? {
        let (raw, line) = split(token)
        var p = raw
        if p.hasPrefix("file://") { p = String(p.dropFirst(7)) }
        if p == "~" || p.hasPrefix("~/") { p = home + p.dropFirst() }
        // git prints a/src/x.py and b/src/x.py in diffs.
        let candidates: [String]
        if p.hasPrefix("/") {
            candidates = [p]
        } else {
            var rel = [p]
            if p.hasPrefix("a/") || p.hasPrefix("b/") { rel.append(String(p.dropFirst(2))) }
            candidates = dirs.flatMap { d in rel.map { (d as NSString).appendingPathComponent($0) } }
        }
        for c in candidates {
            let full = (c as NSString).standardizingPath
            if isFile(full) { return Target(path: full, line: line) }
        }
        return nil
    }

    public static func isFile(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && !dir.boolValue
    }

    /// A process's working folder, so `cd src` then `ls` links names in src.
    public static func cwd(of pid: Int32) -> String? {
        #if !os(macOS)
        return nil
        #else
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
        #endif
    }
}
