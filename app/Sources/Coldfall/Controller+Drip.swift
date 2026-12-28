// The yeti in the notch, and asking him.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    func watchMainWindow() {
        for (n, closed) in [(NSWindow.willCloseNotification, true), (NSWindow.didBecomeKeyNotification, false)] {
            NotificationCenter.default.addObserver(forName: n, object: window, queue: nil) { [weak self] _ in self?.mainClosed = closed }
        }
    }

    /// The shortcut and his name, from Settings. Never in a snapshot.
    func applyAssistant() {
        ask.name = Assistant.cleanName(ui.assistantName)
        ask.end()
        guard ui.assistantOn, !CommandLine.arguments.contains("--snapshot") else { askKey.set(nil) {}; return }
        if !askKey.set(GlobalKey.choice(ui.assistantKey), { [weak self] in self?.ask.toggle() }) {
            notifier.notice(id: "assistant.key", title: "\(GlobalKey.choice(ui.assistantKey).title) is taken", body: "Another app has that shortcut. Pick another in Settings, Agents, or click him.")
        }
    }

    /// Never in a snapshot: it would sit over the real notch.
    func applyDrip() {
        if ui.dripOn && !CommandLine.arguments.contains("--snapshot") { drip.show() } else { drip.hide() }
    }

    /// To the desk he's reacting to; otherwise just to Coldfall.
    func dripClicked() {
        drip.closeCards()
        // With nothing waiting, clicking him is asking him.
        if ui.assistantOn, companion.mood != .needs { ask.toggle(); return }
        comeForward()
        if let d = companion.desk { showDesk(named: d) }
    }

    /// Coldfall in front, wherever it was.
    func comeForward() {
        // Hidden or minimized, it comes back first.
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
