// Coldfall M1 — the desk switcher.
//
// The agent is the unit of work. Each desk owns a long-lived terminal running
// the vendor's own CLI; switching desks swaps which one is visible without
// touching the process. Close the window, the desk keeps running.

import AppKit
import SwiftTerm
import ColdfallCore

// MARK: - app

final class Controller: NSObject, NSApplicationDelegate, LocalProcessTerminalViewDelegate, NSSplitViewDelegate, NSWindowDelegate, NSMenuDelegate {
    var window: NSWindow!
    let sidebar = SidebarView()
    let tree = FileTreeView()
    /// Where the desk that has the keys is drawn: its cell of the grid.
    var host: NSView { slots[keySlot].view }
    let reader = ReaderView()
    let split = SoftSplitView()
    let meter = MeterBar()
    let watcher = WorkspaceWatcher()
    var desks: [Desk] = []
    var sessions: [String: DeskSession] = [:]
    var visible: DeskSession?
    var ui = UIState.load()
    let deskScroll = NSScrollView()
    let strip = TitleStrip()
    var rail: NSSplitView!
    /// The middle column: a header naming the desk, and the terminal under it.
    let center = NSView()
    let tabs = TabBar()
    /// The reader's home when it is docked beside the terminal (the default).
    let readerPane = NSView()
    /// Collapses the meter to nothing when it is toggled off.
    var meterZero: NSLayoutConstraint!
    let palette = Palette()
    let updates = Updates()
    var promptHelper: PromptHelper?

    /// Held for the app's life: no App Nap. macOS slows the timers of an app
    /// that is in the background, and Coldfall's are the point of it (status
    /// for coldfall-cli, desks noticed waiting, schedules). Measured: status
    /// went 16 seconds between writes on an idle Mac, past what coldfall-cli
    /// allows. The Mac can still sleep.
    var noNap: NSObjectProtocol?

    /// The phone's chat view (see Chat): each desk's transcript, when it was
    /// last looked for, and the reader that follows them.
    var chatSources: [String: (path: String?, at: Date)] = [:]
    var chatFinding = Set<String>()
    var chatJobs = Set<String>()
    var chatDone: [String: Chat.View?] = [:]
    let chatTail = Chat.Tail()

    /// For Shortcuts and Siri (see Intents.swift), which run inside the app.
    static weak var shared: Controller?

    /// Your shortcuts from keys.json over the built-in ones (see KeyMap).
    /// Problems in the file are kept for Settings to show.
    var keyMapProblems: [String] = []
    var keyMapStamp: Date?

    // MARK: - schedules

    let schedules = SchedulesPanel()
    /// The due time each schedule was last dealt with, from the run log.
    lazy var scheduleHandled: [String: Date] = {
        var m: [String: Date] = [:]
        for r in Schedule.runs() { m[r.name] = max(m[r.name] ?? .distantPast, Date(timeIntervalSince1970: r.at)) }
        return m
    }()
    let schedulesSince = Date()

    // MARK: - conversations

    let transcripts = TranscriptsPanel()

    // MARK: - back, forward, reopen

    var history = VisitHistory()
    var closedDesks = ClosedDesks()
    /// Going back or forward mustn't itself count as a new visit.
    var steppingHistory = false

    /// A desk saving its notes before it stops (WrapUp).
    struct Wrapping {
        let session: DeskSession, code: String, sent: Date
        var reply: WrapUp.Reply?
        var replyAt = Date()
        var carriedOn = false
    }
    var wraps: [String: Wrapping] = [:]

    /// Desks that asked to close themselves, until their reply is finished.
    var closeAsked: [String: (session: DeskSession, at: Date)] = [:]
    var wrapTimer: Timer?
    var wrapReading = false
    let wrapTail = Chat.Tail()

    /// The last week's report, for budgets on desks and the Start screen.
    var lastReport: Usage.Report?

    /// The desk shown at launch, or stopped, and not yet started. By name,
    /// not index: the list moves under it.
    var waitingName: String?
    /// Desks that were running when Coldfall last closed and aren't back.
    var restoreOffer: [String] = []
    var stoppedNote: NSView?

    // MARK: - keep active groups on top

    /// When each desk was last opened, for "most recently used".
    var lastVisited: [String: Date] = [:]
    var liveTimer: Timer?
    var lastLiveApply = Date.distantPast

    // MARK: - opening desks from outside (coldfall-cli open)

    var lastRemoteServe = Date.distantPast
    var lastRemoteStatus = Date.distantPast

    // MARK: - agents installed after the first run

    var offerTimer: Timer?

    var inventoryWindow: InventoryWindow?
    /// Desks whose servers, hooks, skills or plugins changed since they were
    /// last looked at: name -> how many. Shown on the desk's row.
    var inventoryNews: [String: Int] = [:]

    /// The cross-vendor bridge: drive the mailbox rather than invent a protocol.
    var updateWindow: UpdateWindow?

    var settings: SettingsWindow?
    var welcome: WelcomeWindow?

    /// desks.toml as this app last read or wrote it. Anything else on disk
    /// was written by someone else.
    var knownConfig: String?
    let configWatcher = DeskConfigWatcher(path: DeskConfig.path)

    var agentsPanel: AgentsPanel?
    var appearanceObserver: NSKeyValueObservation?

    /// Refresh the activity badges once a second.
    ///
    /// Polled rather than event-driven on purpose: "finished" is inferred from
    /// output STOPPING, and nothing fires an event when data does not arrive.
    /// A one-second tick against a handful of desks costs nothing.
    /// What desks' agents have said about being done (see DoneSignal).
    let doneSignals: DoneSignal.Reader = { DoneSignal.trim(); LogTrim.atLaunch(); return DoneSignal.Reader() }()

    /// Claude desks that say they need you: has the conversation gone on
    /// since (see MovedOn)? Checked every few seconds, only while one is
    /// asking, off the main thread. The conversation file is looked up once
    /// per question.
    var movedOnTimer: Timer?
    var movedOnBusy = false
    var movedOnPaths: [String: (at: Date, path: String)] = [:]
    var activityTimer: Timer?
    /// Each desk's state as of the last tick, to notice it change.
    var lastActivity: [String: DeskActivity] = [:]
    /// The same, as last announced (see MovedOn.hold).
    var lastTold: [String: DeskActivity] = [:]
    /// The agent's report each desk was last alerted for (see NotifyRule).
    var lastAlerted: [String: Date] = [:]
    /// Each desk's notice a phone was last told of, by its time (see Notice).
    var noticePhoned: [String: Double] = [:]
    let notifier = Notifier()
    var inboxServer: InboxServer?
    let phonePush = PhonePush()
    /// The report each desk's phone notice last went out for (see PhoneRule).
    var phoneAlerted: [String: Date] = [:]
    let peek = PeekPanel()
    let feed = FeedPanel()
    /// Decisions part way through being answered, by id (Controller+Decisions).
    var decisionState: [String: FeedPanel.DecisionCard.State] = [:]
    var decisionNotes: [String: String] = [:]
    var decisionWork: [String: DispatchWorkItem] = [:]
    let changes = ChangesPanel()
    /// The Family Connector, when it runs and has let Coldfall in.
    let connector = ConnectorWatch()

    // MARK: - two desks side by side

    /// The desk shown next to the one on screen, if any. It is a whole desk
    /// with its own agent, not a pane of the first.
    /// One place in the grid of desks on screen.
    final class DeskSlot {
        let view = NSView()
        var session: DeskSession?
    }
    /// The desks on screen, in order. Always at least one place; the one at
    /// `keySlot` holds `visible`, the desk the keys, the list and the tabs
    /// are on.
    var slots = [DeskSlot()]
    var keySlot = 0
    /// Desks in windows of their own (see DeskWindows.swift).
    var deskWindows: [String: DeskWindow] = [:]
    /// Set as Coldfall quits, so the desk windows closing with it are remembered.
    var quittingNow = false
    let deskSplit = DeskGridView()

    var besideMenu = NSMenu(title: "Open Beside")
    // MARK: tab order and tab groups (TabLayout in the core)

    /// The row's tabs as last drawn, folded ones left out.
    var tabRow: [String] = []
    var snapshotting: Set<String> = []

    // MARK: - Drip, in the notch

    let drip = DripWindow()
    let ask = AssistantPanel()
    var mainClosed = false
    let askKey = GlobalKey()
    var companion = Companion()

    // MARK: - an agent with no desk yet (NewAgents)

    var newAgents: [NewAgents.Found] = []
    var newAgentsBusy = false

    // MARK: - the Claude setup check (SetupCheck)

    var setupBusy = false
    /// First asked about two minutes in, clear of everything a launch does.
    var setupLast = Date().addingTimeInterval(-480)

    // MARK: - "wrap up?" (WrapNote)

    /// Desks with the note up, and how often each was summarised this week.
    var wrapNotes: [String: Int] = [:]
    let wrapReader = WrapNote.Reader()
    var wrapBusy = false
    /// First looked at a minute in, clear of everything a launch does.
    var wrapLast = Date().addingTimeInterval(-540)

    // MARK: - helper agents (Helpers)

    var helperReaders: [String: Helpers.Reader] = [:]
    /// What each desk asked to restart is waiting for (RestartDesk).
    var restartWaits: [String: String] = [:]
    /// The window is up; files that came before it (application(_:open:)).
    var launchedWindow = false
    var openAtLaunch: [URL] = []
    var helperLists: [String: [Helpers.Helper]] = [:]
    var helpersWindows: [String: HelpersWindow] = [:]
    var helpersBusy = false

    // MARK: - Antigravity's and Codex's quota (QuotaProbe)

    var quotaBusy = false
    /// First asked half a minute in, once the login shell's PATH is known.
    var quotaLast = Date().addingTimeInterval(-570)

    // MARK: - pull requests (PRWatch)

    /// The last answer for each folder asked about, as alerts.
    var prAlerts: [PRWatch.Alert] = []
    /// Claude sourcing (SourcingUI.swift): what GitHub said last, and the pass.
    var sourcingTasks: [Sourcing.Task] = []
    var sourcingProposals: [Sourcing.Proposal] = []
    var sourcingBusy = false
    var sourcingLast = Date.distantPast
    var sourcingMe: String?
    /// The state each desk's banner was last posted for, so one state is one banner.
    var prBannered: [String: String] = [:]
    var prBusy = false
    var prLast = Date.distantPast

    /// The question last answered from a card, per desk.
    var lastAnswer: [String: (asked: Prompt, at: Date)] = [:]

    /// Memory per desk, sampled every five seconds from one `ps` call off the
    /// main thread. Cheap enough to leave on, and it answers "which desk is
    /// the heavy one" before you have to go looking in Activity Monitor.
    var memory: [String: String] = [:]
    var memoryTimer: Timer?
    var memoryBusy = false
    var memoryTick = 0

    // MARK: - the Mac's memory (MacMemory)

    let memoryWindow = MemoryWindow()
    var macStats: MacMemory.Stats?
    var macOwners: [MacMemory.Owner] = []
    /// What "Stop What It Started" would end, per running desk (kb).
    var macStarted: [String: Int] = [:]
    var macLevel: MacMemory.Level = .fine
    var macBusy = false
    let launched = Date()
    /// Running desks whose agent is an older build than the installed one.
    var agentBehind: [String: AgentBuild.Behind] = [:]
    /// Held desks started by a Coldfall that has quit (LocalNetwork).
    var cutOff: Set<String> = []
    var macTimer: Timer?
    var leftovers = Leftovers()
    var criticalSince: Date?
    var lastHeal: Date?
    /// What Coldfall did about memory by itself, newest last.
    var healLog: [String] = []
    var memoryCardDismissed = false
    /// Snapshots only: every desk gets its buttons, as if running.
    var memoryDemo = false

    /// Every 15 seconds, off the main thread and never two at once: the
    /// Mac's state, one `ps` table, who holds what, and what desks started.
    // MARK: - other machines (RemoteDesk)

    /// Whether each host a desk runs on answered the last time it was asked.
    var hostAnswers: [String: Bool] = [:]
    /// Signals and transcripts from those machines (RemoteLink).
    let remote = RemoteLink()
    var hostBusy = false
    var hostTimer: Timer?
    var warnedAboutAxis = false
    var clickMonitor: Any?

    var meterPanel: MeterPanel?

    var mailPanel: MailboxPanel?

    // MARK: - the reader: a pane by default, its own window when popped out

    var readerWindow: NSWindow?
    let readerWindowBox = NSView()

    // MARK: - Activity, in the reader's column (ActivityView)

    let activity = ActivityView()
    var activityLimits: [VendorLimits] = []
    var activityLimitsAt = Date.distantPast
    var activityLimitsBusy = false

    /// The reader's width when it was last on screen, to put it back at.
    var readerWidth: CGFloat = 0

    var deskUnderTabs: NSLayoutConstraint!
    var deskAtTop: NSLayoutConstraint!
    var simpleItem: NSMenuItem?

    /// The desk in a --snapshot, which starts no session to be visible.
    var snapDesk: String?
}

/// Tab in the New File box fills in the suggested name.
final class TabFill: NSObject, NSTextFieldDelegate {
    let name: String?
    init(_ name: String?) { self.name = name }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.insertTab(_:)), let n = name, textView.string.isEmpty else { return false }
        textView.string = n
        return true
    }
}
