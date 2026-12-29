import AppKit
import ColdfallCore

/// Rebuild and update Coldfall from inside Coldfall.
///
/// You cannot replace a running binary in place — macOS keeps the executable
/// mapped — but you do not need to. Build, then relaunch.
///
/// A relaunch is still not free. Desks Coldfall launches itself reopen their
/// conversation (see `Resume`), and desks with their own command decide for
/// themselves, but anything a desk is in the middle of is cut off. So the
/// sheet names the desks it is about to end.
///
/// For an open-source app this is the difference between "upgrade by opening a
/// terminal and remembering three commands" and "press Update".
enum SelfUpdate {

    /// Where this bundle was built from. Recorded at build time rather than
    /// guessed, and absent for a bundle shipped without source — in which case
    /// the app says so instead of inventing a path.
    static var sourceRoot: String? {
        guard let p = Bundle.main.object(forInfoDictionaryKey: "DWSourceRoot") as? String,
              !p.isEmpty,
              FileManager.default.fileExists(atPath: (p as NSString).appendingPathComponent("app/Package.swift"))
        else { return nil }
        return p
    }

    static var builtAt: String? {
        Bundle.main.object(forInfoDictionaryKey: "DWBuiltAt") as? String
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// Run a command in the source root, streaming output to a handler.
    static func run(_ argv: [String], cwd: String,
                    onLine: @escaping (String) -> Void,
                    done: @escaping (Int32) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", argv.map(Shell.quote).joined(separator: " ")]
            p.currentDirectoryURL = URL(fileURLWithPath: cwd)
            var env = ProcessInfo.processInfo.environment
            // A build launched from inside an agent session inherits its
            // markers; strip them for the same reason desks do.
            ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"].forEach { env[$0] = "" }
            p.environment = env
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = pipe
            p.standardInput = FileHandle.nullDevice

            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    s.split(separator: "\n").forEach { onLine(String($0)) }
                }
            }
            do { try p.run() } catch {
                DispatchQueue.main.async { onLine("could not start: \(error)"); done(1) }
                return
            }
            p.waitUntilExit()
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { done(p.terminationStatus) }
        }
    }

    /// Which desks have a live process right now. Set by the controller, which
    /// is the only thing that knows; a closure rather than a reference so this
    /// window does not reach back into the app to ask.
    static var runningDesks: () -> [String] = { [] }
    /// Desks that keep running through a relaunch, on this Mac, and which of
    /// them come back where they were when restarted.
    static var heldDesks: () -> (all: [String], restartable: [String]) = { ([], []) }
    /// Desks that keep the home network through it too (see Keeper).
    static var keptDesks: () -> [String] = { [] }
    /// Remember to restart those once relaunched (LocalNetwork.Pending).
    static var restartLater: ([String]) -> Void = { _ in }
    static var wantsRestart = false

    /// Ask about files edited in the reader and not saved. False if the
    /// person cancelled. Set by the controller, like `runningDesks`.
    static var settleEdits: () -> Bool = { true }

    /// Replace the running app with the one just built.
    ///
    /// Relaunching has to outlive this process, so it is handed to a detached
    /// shell that waits for us to exit first. Doing it from inside the app
    /// races the very binary being replaced.
    /// Where the rebuilt app lands: next to the running one, under the
    /// current name.
    ///
    /// Two faults this avoids. Relaunching `Bundle.main.bundlePath` reopens
    /// whatever is running, so anyone updating across the rename from
    /// Deskwork.app would rebuild `Project Coldfall.app` and then relaunch the
    /// old, un-rebuilt bundle — back in the stale version with no sign why.
    /// And building into a fixed ~/Applications meant an app kept in
    /// /Applications updated a second copy it never opened.
    static var installDir: String {
        (Bundle.main.bundlePath as NSString).deletingLastPathComponent
    }
    static var rebuiltBundle: String {
        (installDir as NSString).appendingPathComponent("Project Coldfall.app")
    }

    /// Set while an update relaunches Coldfall: held desks keep running
    /// without asking.
    static var relaunching = false

    /// An update is building, from the window or asked for by the CLI.
    static var busy = false

    static func steps(pull: Bool) -> [(String, [String])] {
        (pull ? [("pulling", ["git", "pull", "--ff-only"])] : []) + [("building", ["./scripts/build-app.sh", installDir])]
    }

    /// The same update with nobody at the Mac (`coldfall-cli update`). `blocked`
    /// is asked again once it's built, for what came up meanwhile. No desk is
    /// restarted after it.
    static func unattended(root: String, pull: Bool, blocked: @escaping () -> String?) {
        busy = true
        let todo = steps(pull: pull), from = version
        func fail(_ why: String) { busy = false; ExitLog.note("update stopped: \(why)"); UpdateAsk.write(.init(.failed, why: why, from: from)) }
        func next(_ i: Int) {
            guard i < todo.count else {
                if let why = blocked() { fail("it's built, but " + why); return }
                UpdateAsk.write(.init(.relaunching, from: from))
                wantsRestart = false
                relaunch(root: root)
                return
            }
            let (label, argv) = todo[i]
            UpdateAsk.write(.init(label == "pulling" ? .pulling : .building, from: from))
            var tail: [String] = []
            run(argv, cwd: root, onLine: { tail.append($0); if tail.count > 20 { tail.removeFirst() } }) { code in
                code == 0 ? next(i + 1) : fail(UpdateAsk.reason(label, code: code, output: tail))
            }
        }
        next(0)
    }

    static func relaunch(root: String) {
        relaunching = true
        restartLater(wantsRestart ? heldDesks().restartable : [])
        // Prefer the bundle the build just produced; fall back to the running
        // one only if the build somehow put nothing there.
        let path = FileManager.default.fileExists(atPath: rebuiltBundle)
            ? rebuiltBundle : Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        // build-app.sh won't replace the app while this one runs from it (see
        // scripts/install-app.sh): the build waits in dist/, and goes in once
        // this process has exited. Held desks keep running through an update,
        // on the old build until each is next started, as they always have.
        let pending = (root as NSString).appendingPathComponent("dist/Project Coldfall.app")
        let install = (root as NSString).appendingPathComponent("scripts/install-app.sh")
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; "
            + "if [ -d \(Shell.quote(pending)) ]; then \(Shell.quote(install)) \(Shell.quote(pending)) \(Shell.quote(installDir)) --with-held-desks; fi; "
            + "open \(Shell.quote(path))"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", script]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// A small window that shows the build as it happens, because a progress
/// spinner on a two-minute compile tells you nothing about whether it is stuck.
final class UpdateWindow: NSWindowController {
    private let log = NSTextView()
    private let status = NSTextField(labelWithString: "")
    private let goBtn = NSButton()
    private let running = NSTextField(wrappingLabelWithString: "")
    private let held = NSTextField(wrappingLabelWithString: "")
    private let again = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let pullToggle = NSButton(checkboxWithTitle: "Pull latest changes first", target: nil, action: nil)
    private var root: String
    private var busy = false
    /// Built, and only the relaunch is left: it was cancelled over unsaved edits.
    private var built = false

    init(root: String) {
        self.root = root
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "Update Project Coldfall"
        build()
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let c = window?.contentView else { return }
        log.isEditable = false
        log.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        log.textContainerInset = NSSize(width: 8, height: 6)
        log.isVerticallyResizable = true
        log.autoresizingMask = [.width]
        log.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.documentView = log
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let head = NSTextField(wrappingLabelWithString:
            "Version \(SelfUpdate.version)"
            + (SelfUpdate.builtAt.map { ", built \($0)" } ?? "")
            + "\nSource: \((root as NSString).abbreviatingWithTildeInPath)"
            + "\n\nBuilds from source, then relaunches.")
        head.font = .systemFont(ofSize: 11.5)
        head.textColor = .secondaryLabelColor

        // Name what is about to be ended, and be honest that it is not free.
        running.font = .systemFont(ofSize: 11.5)
        running.preferredMaxLayoutWidth = 660
        let live = SelfUpdate.runningDesks().sorted()
        let keeps = SelfUpdate.heldDesks()
        held.font = .systemFont(ofSize: 11.5); held.textColor = .systemOrange; held.preferredMaxLayoutWidth = 660
        held.stringValue = keeps.all.isEmpty ? "" : LocalNetwork.beforeUpdate(keeps.all.sorted())
        held.isHidden = keeps.all.isEmpty
        again.title = LocalNetwork.restartAfter(keeps.restartable.count)
        again.toolTip = "Each picks up its conversation again. One that's working, asking you something or running a job in the background is left until it's done."
        again.isHidden = keeps.restartable.isEmpty
        again.state = .off
        running.isHidden = live.isEmpty && !keeps.all.isEmpty
        let kept = SelfUpdate.keptDesks()
        if live.isEmpty, !kept.isEmpty {
            running.isHidden = false
            running.stringValue = LocalNetwork.keptThroughUpdate(kept.sorted())
            running.textColor = .secondaryLabelColor
        } else if live.isEmpty {
            running.stringValue = "No desks are running, so nothing is lost."
            running.textColor = .secondaryLabelColor
        } else {
            running.stringValue = "Relaunching ends \(live.count) running "
                + "desk\(live.count == 1 ? "" : "s") — \(live.joined(separator: ", ")) — "
                + "and anything they are in the middle of stops. Desks Coldfall starts "
                + "itself pick up the same conversation; desks with their own command "
                + "run it again."
            running.textColor = .systemOrange
        }
        head.preferredMaxLayoutWidth = 660

        pullToggle.state = .on
        goBtn.title = "Update and relaunch"
        goBtn.bezelStyle = .rounded
        goBtn.keyEquivalent = "\r"
        goBtn.target = self; goBtn.action = #selector(go)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor

        let row = NSStackView(views: [pullToggle, NSView(), status, goBtn])
        row.orientation = .horizontal; row.spacing = 10
        let stack = NSStackView(views: [head, running, held, again, scroll, row])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: c.topAnchor),
            stack.bottomAnchor.constraint(equalTo: c.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 260),
        ])
    }

    private func say(_ s: String) {
        log.string += s + "\n"
        log.scrollToEndOfDocument(nil)
    }

    /// The build is ready: relaunch, unless there are edits to keep. Asked
    /// here because relaunch() hands over to a shell that waits for this app
    /// to exit, and past that point there is no way to cancel.
    private func finish() {
        guard SelfUpdate.settleEdits() else {
            built = true
            busy = false; SelfUpdate.busy = false
            goBtn.title = "Relaunch"
            goBtn.isEnabled = true
            status.stringValue = "ready when you are"
            say("\nNot relaunched: you have changes to save. The new version is built. Press Relaunch when you're ready.")
            return
        }
        relaunch()
    }

    private func relaunch() {
        SelfUpdate.wantsRestart = again.state == .on && !again.isHidden
        SelfUpdate.relaunch(root: root)
    }

    @objc private func go() {
        guard !busy else { return }
        guard !SelfUpdate.busy else { status.stringValue = "already updating"; return }
        // Before the build, so nobody comes back to a question that has held
        // it up. Asked again before the relaunch, for edits made meanwhile.
        guard SelfUpdate.settleEdits() else { return }
        if built { relaunch(); return }
        busy = true; SelfUpdate.busy = true; goBtn.isEnabled = false
        log.string = ""

        let steps = SelfUpdate.steps(pull: pullToggle.state == .on)

        func next(_ i: Int) {
            guard i < steps.count else {
                status.stringValue = "relaunching"
                say("\nrelaunching…")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.finish() }
                return
            }
            let (label, argv) = steps[i]
            status.stringValue = label
            say("$ " + argv.joined(separator: " "))
            SelfUpdate.run(argv, cwd: root, onLine: { [weak self] in self?.say("  " + $0) }) { [weak self] code in
                // The window was replaced while it built: this update goes no further.
                guard let self else { SelfUpdate.busy = false; return }
                if code != 0 {
                    // A failed build must not relaunch: that would replace a
                    // working app with nothing.
                    self.status.stringValue = "\(label) failed — nothing was changed"
                    self.say("\n\(label) exited \(code). The running app is untouched.")
                    self.busy = false; SelfUpdate.busy = false; self.goBtn.isEnabled = true
                    return
                }
                next(i + 1)
            }
        }
        next(0)
    }
}
