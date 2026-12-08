import AppKit
import ColdfallCore

/// One entry in the tree. Children load lazily — a workspace can hold thousands
/// of files and the tree should cost nothing until you open a folder.
final class FileNode {
    /// The explorer lists dotfiles (Show Hidden Files, cmd-shift-period).
    static var showHidden = false
    let url: URL
    let isDir: Bool
    private var loaded = false
    private var kids: [FileNode] = []

    init(url: URL) {
        self.url = url
        self.isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    var name: String { url.lastPathComponent }
    /// A folder that opens in the tree (.git is listed but stays shut).
    var opens: Bool { isDir && TreeChange.opens(folder: name) }

    var children: [FileNode] {
        guard opens else { return [] }
        if !loaded {
            loaded = true
            let items = ((try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey],
                options: [])) ?? [])
                .filter { TreeChange.shows($0.lastPathComponent, hidden: Self.showHidden) }
            // Keep the nodes still there, so folders open below stay open.
            let old = Dictionary(kids.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            kids = items
                .map { old[$0.lastPathComponent] ?? FileNode(url: $0) }
                .sorted {
                    if $0.isDir != $1.isDir { return $0.isDir }        // folders first
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
        }
        return kids
    }

    /// Read the folder again next time; the nodes still there are kept.
    func invalidate() { loaded = false }

    /// Each folder loaded so far, with the names it lists, keyed by path.
    func listed(into out: inout [String: Set<String>], nodes: inout [String: FileNode]) {
        guard opens, loaded else { return }
        out[url.path] = Set(kids.map(\.name))
        nodes[url.path] = self
        for k in kids { k.listed(into: &out, nodes: &nodes) }
    }
}

final class FileTreeView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onOpen: ((URL) -> Void)?
    /// The + beside Explorer: a new file in this folder.
    var onNewFile: (() -> Void)?
    private let newBtn = NSButton()
    /// Last move, so cmd-z can put it back. One level is enough: the undo that
    /// matters is the one immediately after the drag you did not mean.
    private var lastMove: (from: URL, to: URL)?
    private let outline = NSOutlineView()
    private let rootLabel = NSTextField(labelWithString: "")
    private var root: FileNode?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let col = NSTableColumn(identifier: .init("f"))
        col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.rowSizeStyle = .small
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.backgroundColor = .clear
        // Finder-style rearranging. Registering for file URLs means drags from
        // Finder work too, not only drags inside the tree.
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask([.move], forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)

        // What this region is, and which folder it is showing — VS Code's
        // EXPLORER title over the workspace name. Without it the tree was a
        // list of names with nothing to say whose names they were, and the
        // folder changes whenever you switch desks.
        let title = SectionTitle("Explorer")
        addSubview(title)
        newBtn.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: "New File")
        newBtn.imagePosition = .imageOnly
        newBtn.isBordered = false
        newBtn.bezelStyle = .inline
        newBtn.contentTintColor = Theme.ui.dimText
        newBtn.toolTip = "New File in this folder (⌥⌘N)"
        newBtn.target = self
        newBtn.action = #selector(newFilePressed)
        newBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(newBtn)
        rootLabel.translatesAutoresizingMaskIntoConstraints = false
        rootLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        rootLabel.textColor = Theme.ui.text
        rootLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(rootLabel)

        outline.rowHeight = 22
        outline.indentationPerLevel = 12

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            newBtn.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            newBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            rootLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            rootLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            rootLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: rootLabel.bottomAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    /// NSResponder.init() is inherited and does NOT route through init(frame:),
    /// so a bare FileTreeView() would skip all setup and render an empty pane.
    convenience init() { self.init(frame: .zero) }

    @objc private func newFilePressed() { onNewFile?() }

    func setRoot(_ path: String) {
        root = FileNode(url: URL(fileURLWithPath: path))
        rootLabel.stringValue = (path as NSString).lastPathComponent
        rootLabel.toolTip = (path as NSString).abbreviatingWithTildeInPath
        outline.reloadData()
    }

    func refresh() {
        root?.invalidate()
        outline.reloadData()
    }

    /// Every folder loaded so far lists again (Show Hidden Files changed);
    /// folders open stay open, since their nodes are kept.
    func relistAll() {
        guard let root else { return }
        var listed: [String: Set<String>] = [:], nodes: [String: FileNode] = [:]
        root.listed(into: &listed, nodes: &nodes)
        nodes.values.forEach { $0.invalidate() }
        outline.reloadData()
    }

    /// Files changed: reload only the shown folders whose listing is now
    /// different (see TreeChange). Edits to files already listed reload nothing.
    func refresh(changed urls: [URL]) {
        guard let root else { return }
        var listed: [String: Set<String>] = [:], nodes: [String: FileNode] = [:]
        root.listed(into: &listed, nodes: &nodes)
        let hidden = FileNode.showHidden
        for dir in TreeChange.folders(changed: urls.map(\.path), listed: listed,
                                      list: { TreeChange.names(in: $0, hidden: hidden) }) {
            guard let n = nodes[dir] else { continue }
            n.invalidate()
            outline.reloadItem(n === root ? nil : n, reloadChildren: true)
        }
    }

    @objc private func clicked() {
        guard let n = outline.item(atRow: outline.clickedRow) as? FileNode else { return }
        if n.isDir {
            guard n.opens else { return }
            outline.isItemExpanded(n) ? outline.collapseItem(n) : outline.expandItem(n)
        } else {
            onOpen?(n.url)
        }
    }

    func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? FileNode)?.children.count ?? (root == nil ? 0 : root!.children.count)
    }
    func outlineView(_ v: NSOutlineView, child i: Int, ofItem item: Any?) -> Any {
        ((item as? FileNode) ?? root!).children[i]
    }
    func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileNode)?.opens ?? false
    }
    // MARK: - drag and drop

    func outlineView(_ v: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        (item as? FileNode)?.url as NSURL?
    }

    func outlineView(_ v: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        // Only ever drop INTO a folder. Dropping between rows would imply an
        // ordering the filesystem does not have.
        guard index == NSOutlineViewDropOnItemIndex else { return [] }
        guard let dest = (item as? FileNode) ?? root, dest.isDir else { return [] }
        guard let urls = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty else { return [] }
        // Refuse a folder onto itself or into its own subtree, which would
        // otherwise silently destroy it.
        for u in urls {
            if u == dest.url { return [] }
            if dest.url.path.hasPrefix(u.path + "/") { return [] }
            if u.deletingLastPathComponent() == dest.url { return [] }   // already there
        }
        return .move
    }

    func outlineView(_ v: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard let dest = (item as? FileNode) ?? root, dest.isDir,
              let urls = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty else { return false }

        // Moving files is the one destructive thing this window can do, so it
        // asks — naming what moves and where, rather than a generic "are you
        // sure". Agents are writing in this tree; a silent move is how you lose
        // work you cannot find again.
        let names = urls.map { $0.lastPathComponent }
        let a = NSAlert()
        a.messageText = urls.count == 1
            ? "Move \(names[0]) into \(dest.name)?"
            : "Move \(urls.count) items into \(dest.name)?"
        a.informativeText = (urls.count == 1 ? "" : names.prefix(8).joined(separator: ", ")
                             + (urls.count > 8 ? ", and \(urls.count - 8) more" : "") + "\n\n")
            + "To:  " + (dest.url.path as NSString).abbreviatingWithTildeInPath
            + "\n\nThis moves the files on disk. cmd-z undoes the last move."
        a.addButton(withTitle: "Move"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return false }

        var moved = 0
        var failures: [String] = []
        for u in urls {
            let target = dest.url.appendingPathComponent(u.lastPathComponent)
            if FileManager.default.fileExists(atPath: target.path) {
                failures.append("\(u.lastPathComponent): something with that name is already there")
                continue
            }
            do {
                try FileManager.default.moveItem(at: u, to: target)
                lastMove = (from: target, to: u)      // reversed, ready to undo
                moved += 1
            } catch {
                failures.append("\(u.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            let e = NSAlert()
            e.messageText = moved > 0 ? "Moved \(moved), but not all of them" : "Nothing moved"
            e.informativeText = failures.joined(separator: "\n")
            e.runModal()
        }
        refresh()
        return moved > 0
    }

    /// cmd-z. Only the last move, and only if nothing has taken its place.
    @objc func undoLastMove() {
        guard let m = lastMove else { NSSound.beep(); return }
        guard !FileManager.default.fileExists(atPath: m.to.path) else {
            let a = NSAlert()
            a.messageText = "Cannot undo"
            a.informativeText = "Something is already at \(m.to.lastPathComponent)."
            a.runModal(); return
        }
        try? FileManager.default.moveItem(at: m.from, to: m.to)
        lastMove = nil
        refresh()
    }

    func outlineView(_ v: NSOutlineView, viewFor col: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? FileNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = v.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
            let c = NSTableCellView(); c.identifier = id
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.imageScaling = .scaleProportionallyDown
            c.addSubview(icon); c.imageView = icon
            let t = NSTextField(labelWithString: "")
            // A proportional face at 13, VS Code's explorer size. Monospace
            // suits code, not a list of names, and read as cramped here.
            t.font = .systemFont(ofSize: 13)
            t.lineBreakMode = .byTruncatingMiddle
            t.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(t); c.textField = t
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2),
                icon.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 15),
                icon.heightAnchor.constraint(equalToConstant: 15),
                t.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
                t.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                t.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            ])
            return c
        }()
        // The disclosure control is the outline view's own, which turns when a
        // folder opens. A typed ▸ used to sit in front of every folder and
        // never changed, whatever state the folder was in.
        cell.textField?.stringValue = n.name
        // Dotfiles a step quieter, as Finder shows them.
        cell.textField?.textColor = n.name.hasPrefix(".") ? Theme.ui.dimText : Theme.ui.text
        let symbol = n.isDir ? "folder.fill" : "doc.text"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.imageView?.image = img
        cell.imageView?.contentTintColor = n.isDir ? Theme.ui.accent.withAlphaComponent(0.85) : Theme.ui.dimText
        return cell
    }

    /// Repaint after a light/dark flip.
    func restyle() {
        rootLabel.textColor = Theme.ui.text
        outline.reloadData()
    }
}
