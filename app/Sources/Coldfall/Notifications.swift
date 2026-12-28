// What the app's windows tell each other.

import Foundation

extension Notification.Name {
    /// desks.toml was reloaded; open windows showing desks should refresh.
    static let coldfallDesksReloaded = Notification.Name("coldfallDesksReloaded")
    /// Settings changed something the controller keeps in ui.json.
    static let coldfallFreshStartChanged = Notification.Name("coldfallFreshStartChanged")
    static let coldfallKeepRunningChanged = Notification.Name("coldfallKeepRunningChanged")
    static let coldfallSleepChanged = Notification.Name("coldfallSleepChanged")
    static let coldfallTerminalChanged = Notification.Name("coldfallTerminalChanged")
    static let coldfallNotifyChanged = Notification.Name("coldfallNotifyChanged")
    static let coldfallFixCommandsChanged = Notification.Name("coldfallFixCommandsChanged")
    static let coldfallModelHintsChanged = Notification.Name("coldfallModelHintsChanged")
    static let coldfallSetupCheckChanged = Notification.Name("coldfallSetupCheckChanged")
    static let coldfallWatchPRsChanged = Notification.Name("coldfallWatchPRsChanged")
    static let coldfallMemoryHealChanged = Notification.Name("coldfallMemoryHealChanged")
    /// ["desk": name, "model": model or ""] from the usage window.
    static let coldfallSetDeskModel = Notification.Name("coldfallSetDeskModel")
    static let coldfallAssistantChanged = Notification.Name("coldfallAssistantChanged")
    static let coldfallDripChanged = Notification.Name("coldfallDripChanged")
    static let coldfallInboxChanged = Notification.Name("coldfallInboxChanged")
    static let coldfallPushChanged = Notification.Name("coldfallPushChanged")
    /// A desk's agent was launched afresh; the object is its DeskSession.
    static let coldfallDeskStarted = Notification.Name("coldfallDeskStarted")
    /// Tailscale answered: this Mac's name, or the inbox's https address, changed.
    static let coldfallInboxFacts = Notification.Name("coldfallInboxFacts")
    static let coldfallReopenSettings = Notification.Name("coldfallReopenSettings")
    /// Settings asked for the Remove Files dialog, which the controller owns.
    static let coldfallOpenUninstall = Notification.Name("coldfallOpenUninstall")
    static let coldfallConfirmStartChanged = Notification.Name("coldfallConfirmStartChanged")
}
