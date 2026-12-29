// Checks that run now and then: helpers, quota, pull requests.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// Every couple of seconds: the helpers of each Claude desk on screen, or
    /// with its helpers window open, read in the background, never twice at once.
    func readHelpers() {
        guard !helpersBusy else { return }
        var names = Set(slots.compactMap { $0.session?.desk }.filter { $0.runtime == "claude" }.map(\.name))
        if let v = visible, v.desk.runtime == "claude" { names.insert(v.desk.name) }
        names.formUnion(helpersWindows.keys)
        names.formUnion(deskWindows.keys.filter { sessions[$0]?.desk.runtime == "claude" })
        if activityShowing { names.formUnion(sessions.filter { $0.value.started && $0.value.desk.runtime == "claude" }.map(\.key)) }
        names.formUnion((ui.restartAsked?.desks ?? []).filter { sessions[$0]?.desk.runtime == "claude" })
        names = names.filter { sessions[$0]?.started == true || helpersWindows[$0] != nil }
        // Desks no longer looked at: their button goes, their reader is let go.
        for n in helperLists.keys where !names.contains(n) {
            helperLists.removeValue(forKey: n); helperReaders.removeValue(forKey: n)
            sessions[n]?.setHelpers(nil, working: false)
        }
        guard !names.isEmpty else { return }
        helpersBusy = true
        let readers = Dictionary(uniqueKeysWithValues: names.map { n in (n, helperReaders[n] ?? Helpers.Reader()) })
        for (n, r) in readers { helperReaders[n] = r }
        // Claude knows a renamed desk by the name its conversation has.
        let titles = Dictionary(desks.map { ($0.name, Reopen.title(of: $0)) }, uniquingKeysWith: { a, _ in a })
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var got: [String: [Helpers.Helper]] = [:]
            let live = Helpers.sessions()
            for (n, r) in readers {
                guard let s = live[titles[n] ?? n] else { got[n] = []; continue }
                got[n] = r.read(folder: Helpers.folder(session: s.id, cwd: s.cwd))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.helpersBusy = false
                let now = Date().timeIntervalSince1970
                for (n, hs) in got {
                    self.helperLists[n] = hs
                    self.sessions[n]?.setHelpers(Helpers.label(hs, now: now), working: hs.contains { $0.working(now: now) })
                    self.helpersWindows[n]?.update(hs, now: now)
                }
            }
        }
    }

    /// A desk's helpers window, opened or brought forward.
    func showHelpers(_ desk: String) {
        let w = helpersWindows[desk] ?? HelpersWindow(desk: desk)
        w.onClose = { [weak self] in self?.helpersWindows.removeValue(forKey: desk) }
        helpersWindows[desk] = w
        w.update(helperLists[desk] ?? [])
        if w.window?.isVisible != true { w.window?.center() }
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
        readHelpers()
    }
    /// Asks each installed CLI for its quota every ten minutes, in the
    /// background, never twice at once; the meter reads the files it saves.
    func probeQuota() {
        guard !CommandLine.arguments.contains("--snapshot"), !quotaBusy, Date().timeIntervalSince(quotaLast) >= 600 else { return }
        quotaBusy = true
        quotaLast = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            QuotaProbe.refresh()
            DispatchQueue.main.async { self?.quotaBusy = false }
        }
    }
    /// What Needs You shows: alerts for desks still listed, not dismissed.
    var prShown: [PRWatch.Alert] {
        guard ui.watchPRs else { return [] }
        return PRWatch.shown(prAlerts, dismissed: ui.prDismissed).filter { a in desks.contains { $0.name == a.desk && !$0.hidden } }
    }

    /// One pass over running desks' folders, in the background, never two at once.
    func checkPullRequests(force: Bool = false) {
        guard ui.watchPRs, !prBusy, force || Date().timeIntervalSince(prLast) >= PRWatch.every else { return }
        let running = Set(sessions.filter { $0.value.started }.keys)
        let targets = PRWatch.targets(desks.filter { !$0.hidden }
                                          .map { ($0.name, $0.resolvedCwd) }, running: running)
        prLast = Date()
        guard !targets.isEmpty else { prAlerts = []; return }
        prBusy = true
        DispatchQueue.global(qos: .utility).async {
            var found: [PRWatch.Alert] = []
            for t in targets {
                if let p = PullRequest.fetch(folder: t.folder), let a = PRWatch.alert(desk: t.desk, pr: p) { found.append(a) }
            }
            DispatchQueue.main.async {
                self.prBusy = false
                guard self.ui.watchPRs else { self.prAlerts = []; return }
                self.prAlerts = found
                let kept = PRWatch.prune(self.ui.prDismissed, alerts: found)
                if kept != self.ui.prDismissed { self.ui.prDismissed = kept; self.ui.save() }
                for a in self.prShown where self.prBannered[a.desk] != a.key {
                    self.prBannered[a.desk] = a.key
                    if self.ui.notifyDesks { self.notifier.notice(id: "pr." + a.desk, title: "\(a.desk): \(a.headline)", body: a.pr.title) }
                }
                self.prBannered = self.prBannered.filter { b in found.contains { $0.desk == b.key } }
            }
        }
    }
}
