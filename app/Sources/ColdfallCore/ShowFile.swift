import Foundation

/// `coldfall-cli show <file>`: a file in Coldfall's reader, without bringing
/// Coldfall forward or taking the keys from whoever is typing. What Finder and
/// `open` hand over goes the same way.
public enum ShowFile {
    /// What was typed, as a full path from the folder it was typed in.
    public static func path(_ typed: String, from folder: String) -> String {
        let p = (typed as NSString).expandingTildeInPath
        return ((p.hasPrefix("/") ? p : (folder as NSString).appendingPathComponent(p)) as NSString).standardizingPath
    }

    /// The same file, though one was reached through a linked folder.
    public static func same(_ a: URL, _ b: URL) -> Bool {
        a == b || (a.lastPathComponent == b.lastPathComponent && a.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path)
    }

    /// Why it can't be shown, or nil.
    public static func problem(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return "Give the file's full path." }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir) else { return "There's no file at \(path)." }
        if dir.boolValue { return "\(path) is a folder. Give a file in it." }
        // A pipe or a device would hang the reader.
        guard (try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath)[.type] as? FileAttributeType) == .typeRegular else { return "\(path) isn't an ordinary file." }
        guard FileManager.default.isReadableFile(atPath: path) else { return "Coldfall can't read \(path)." }
        return nil
    }
}
