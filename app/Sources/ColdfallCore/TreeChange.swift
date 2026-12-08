import Foundation

/// Which folders in the file tree need reloading after files changed.
///
/// The tree used to reload whole on every change an agent made, as often as
/// every half second while desks worked. AppKit's outline view leaves one
/// disclosure button behind for every folder row each time it reloads (checked
/// 2026-12-07: 200 reloads of 7 folder rows left 1,400), so a running Coldfall
/// held about 4,000 of them, with their gesture recognizers and observers,
/// after a day. Most changes are edits to files already listed, which change
/// nothing in the tree; only a file or folder appearing or going does. So
/// only a folder already shown whose listing is now different is reloaded.
public enum TreeChange {
    /// `changed`: paths that changed. `listed`: each folder the tree has
    /// loaded, with the names it shows. `list`: the names a folder holds now.
    /// A change below a folder the tree hasn't loaded counts against the
    /// nearest loaded folder above it (a new folder full of files shows there).
    public static func folders(changed: [String], listed: [String: Set<String>],
                               list: (String) -> Set<String> = { TreeChange.names(in: $0) }) -> [String] {
        var out: [String] = [], checked: Set<String> = []
        for p in changed where matters(p) {
            var dir = (p as NSString).deletingLastPathComponent
            while listed[dir] == nil, dir.count > 1 { dir = (dir as NSString).deletingLastPathComponent }
            guard let shown = listed[dir], checked.insert(dir).inserted else { continue }
            if list(dir) != shown { out.append(dir) }
        }
        return out
    }

    /// The names in a folder as the tree lists them.
    public static func names(in dir: String, hidden: Bool = false) -> Set<String> {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return Set(items.filter { shows($0, hidden: hidden) })
    }

    /// Whether the tree lists a name. Dotfiles only with Show Hidden Files on
    /// (Finder's cmd-shift-period), and never Finder's own .DS_Store.
    public static func shows(_ name: String, hidden: Bool) -> Bool {
        guard name.hasPrefix(".") else { return true }
        return hidden && name != ".DS_Store"
    }

    /// Whether a listed folder opens. A repository's .git is shown, so you can
    /// see the folder is one, but not opened: thousands of objects and nothing
    /// to read there, and git writes in it on every commit.
    public static func opens(folder name: String) -> Bool { name != ".git" }

    /// Whether a change under this path can matter to the tree: with .git
    /// never opened, what git writes inside it never does.
    public static func matters(_ path: String) -> Bool {
        !path.contains("/.git/")
    }
}
