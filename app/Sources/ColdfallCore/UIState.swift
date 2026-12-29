import Foundation

/// Small bits of window state that should survive a restart.
public struct UIState: Codable {
    public var collapsed: [String] = []
    public var treeOnTop: Bool = false
    public var seenWelcome: Bool = false
    /// Layout toggles: cmd-B, cmd-opt-B, cmd-J.
    public var railHidden: Bool = false
    public var readerHidden: Bool = false
    public var readerPoppedOut: Bool = false
    public var meterHidden: Bool = false
    /// "Keep Active Groups on Top" in the rail.
    public var liveRail: Bool = false
    /// The Desks section by priority (needs you, done, working, idle) rather than by group.
    public var desksByPriority: Bool = false
    /// The Desks section lists every desk by name (see DeskListMode).
    public var desksAll: Bool = false
    /// Minutes of nothing before an idle, finished desk is put to sleep; 0 is never.
    public var sleepIdleMinutes: Int = 0
    /// Desks Coldfall put to sleep, shown with a moon until opened again.
    public var sleeping: [String] = []
    /// Which terminal draws a desk started from now on: "classic"
    /// (SwiftTerm) or "ghostty". Ghostty only in builds that carry it.
    public var terminal: String = "classic"
    /// Agents whose "add a desk" offer was waved off with Not now.
    public var dismissedOffers: [String] = []
    /// Whether reopening a big, idle conversation asks about starting fresh
    /// at all. Settings has the switch; a desk can also opt out on its own.
    public var offerFreshStart: Bool = true
    /// Desks that were wrapped up when last stopped: name -> when. Cleared
    /// when the desk starts again, whichever way it starts.
    public var wrappedUp: [String: Double] = [:]
    /// What each of those said comes next (see WrapUp).
    public var wrapNext: [String: String] = [:]
    /// When each desk's "wrap up?" note was last put up (see WrapNote).
    public var wrapNoted: [String: Double] = [:]
    /// Desks to restart after an update, to get their home network back (LocalNetwork).
    public var restartAfterUpdate: LocalNetwork.Pending?
    /// Desks asked to restart once they're idle (RestartDesk).
    public var restartAsked: LocalNetwork.Pending?
    /// How often each desk's conversation was summarised, as last counted (WrapNote).
    public var summarised: [String: WrapNote.Remembered] = [:]
    /// Whether the Claude setup is checked, and what the last look found (see SetupCheck).
    public var setup = SetupCheck.State()
    /// Agent files already there or asked about, by folder (see NewAgents).
    public var agentsKnown: NewAgents.Known = [:]
    /// Each agent's version when Coldfall last looked, to notice updates.
    public var agentVersions: [String: String] = [:]
    /// Updates not yet dismissed: runtime -> [from, to].
    public var agentUpdates: [String: [String]] = [:]
    /// The agent each running desk was started on: launch name ->
    /// [runtime, version] (see PromptCheck).
    public var deskAgents: [String: [String]] = [:]
    /// The version of each agent a desk's choices were last read from.
    public var choicesRead: [String: String] = [:]
    /// The tab row as you arranged it: order and groups (see TabLayout).
    public var tabLayout = TabLayout()
    /// The desk on screen when the app last ran, to open again at launch.
    public var lastDesk: String?
    /// Picking a desk that isn't running shows its Start button first,
    /// rather than starting it on the click. Settings, Desks turns it off.
    public var confirmStart: Bool = true
    /// "Move Ready Desks to Top": a desk that is waiting on you rises to the
    /// top of the rail, under any pinned desks, until you have looked at it.
    public var readyOnTop: Bool = true
    /// Desks keep running when Coldfall quits (see Holder). Off until turned
    /// on in Settings, Desks; a desk can choose for itself in desks.toml.
    public var keepDesksRunning: Bool = false
    /// The desks running when Coldfall last saved, so a restart of the Mac
    /// or a crash can offer to bring them back (see RestoreOffer).
    public var runningDesks: [String] = []
    /// A banner (or, with Coldfall in front, a sound) when a desk you aren't
    /// looking at needs you or finishes, on the agent's own word.
    public var notifyDesks: Bool = true
    /// A fix under a shell pane when a command fails, for Tab (see CommandFix).
    public var fixCommands: Bool = true
    /// The usage window's list of big-model desks with Use Sonnet (see DeskModel). Off until asked
    /// for: quality first, and plenty of room in the plan.
    public var modelHints: Bool = false
    /// The right-hand column shows Activity instead of the reader.
    public var activityShown: Bool = false
    /// The inbox page over Tailscale (see Inbox). Off until turned on.
    public var inboxOn: Bool = false
    /// Notifications to phones that asked for them from the inbox (see
    /// WebPush). Off until turned on: it is the one thing that calls out.
    public var pushOn: Bool = false
    /// Ask GitHub about running desks' pull requests every few minutes (see
    /// PRWatch). Off until turned on.
    public var watchPRs: Bool = false
    /// Desk to the pull-request state whose card was dismissed.
    public var prDismissed: [String: String] = [:]
    /// One line per desk in the rail (View, Compact Desk List).
    public var compactRail: Bool = true
    /// Drip, the character in the notch (see Companion). Beta.
    public var dripOn: Bool = true
    /// Asking him things from any app (see Assistant): off until turned on.
    public var assistantOn: Bool = false
    public var assistantKey: String = "option+space"
    public var assistantName: String = "Soot"
    /// The simple window (View, Simple Window): the desk list and the desk,
    /// nothing else. Welcome turns it on for someone new to agents.
    public var simple: Bool = false
    /// When the Mac has been almost out of memory for a few minutes, put
    /// done, idle desks to sleep, biggest first (see MemoryHeal). Off unless chosen.
    public var memorySleep: Bool = false
    /// The explorer lists dotfiles (.venv, .gitignore): cmd-shift-period.
    public var showHiddenFiles: Bool = false
    /// Every desk that has ever started here. nil in a file from before it
    /// was kept: `startedSoFar` then works it out from what else was saved.
    public var startedDesks: [String]?
    /// Desks in windows of their own (Open in New Window): name -> the
    /// window's frame, x y width height, so each comes back where it was.
    public var deskWindows: [String: [Double]] = [:]
    /// The desks known to have started: the list, or for an older file,
    /// whatever was running, in the tabs, on screen or given an agent.
    public var startedSoFar: Set<String> {
        if let s = startedDesks { return Set(s) }
        var s = Set(runningDesks).union(tabLayout.order).union(deskAgents.keys)
        if let l = lastDesk { s.insert(l) }
        return s
    }
    /// Then, end what a stopped desk left running (see Leftovers). Off unless chosen.
    public var memoryLeftovers: Bool = false
    /// Desks whose messages from other desks wait for review (RelayReview),
    /// and the messages waiting.
    public var reviewMessages: [String] = []
    public var heldRelays: [RelayReview.Held] = []

    public init() {}

    /// Every field is optional on the way in.
    ///
    /// Swift's synthesised decoder THROWS on a missing key rather than using
    /// the default, and load() falls back to a fresh UIState on any failure.
    /// So adding a field used to silently wipe everyone's saved state the
    /// first time they ran the new build: the welcome screen came back and the
    /// tree moved. Decoding each key if present means an older file loads
    /// cleanly and any field added later is safe.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        collapsed       = try c.decodeIfPresent([String].self, forKey: .collapsed) ?? []
        treeOnTop       = try c.decodeIfPresent(Bool.self, forKey: .treeOnTop) ?? false
        seenWelcome     = try c.decodeIfPresent(Bool.self, forKey: .seenWelcome) ?? false
        railHidden      = try c.decodeIfPresent(Bool.self, forKey: .railHidden) ?? false
        readerHidden    = try c.decodeIfPresent(Bool.self, forKey: .readerHidden) ?? false
        readerPoppedOut = try c.decodeIfPresent(Bool.self, forKey: .readerPoppedOut) ?? false
        meterHidden     = try c.decodeIfPresent(Bool.self, forKey: .meterHidden) ?? false
        liveRail        = try c.decodeIfPresent(Bool.self, forKey: .liveRail) ?? false
        desksByPriority = try c.decodeIfPresent(Bool.self, forKey: .desksByPriority) ?? false
        desksAll        = try c.decodeIfPresent(Bool.self, forKey: .desksAll) ?? false
        sleepIdleMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepIdleMinutes) ?? 0
        sleeping = try c.decodeIfPresent([String].self, forKey: .sleeping) ?? []
        terminal = try c.decodeIfPresent(String.self, forKey: .terminal) ?? "classic"
        dismissedOffers = try c.decodeIfPresent([String].self, forKey: .dismissedOffers) ?? []
        offerFreshStart = try c.decodeIfPresent(Bool.self, forKey: .offerFreshStart) ?? true
        wrapNoted = try c.decodeIfPresent([String: Double].self, forKey: .wrapNoted) ?? [:]
        restartAfterUpdate = (try? c.decodeIfPresent(LocalNetwork.Pending.self, forKey: .restartAfterUpdate)) ?? nil
        restartAsked = (try? c.decodeIfPresent(LocalNetwork.Pending.self, forKey: .restartAsked)) ?? nil
        summarised = (try? c.decodeIfPresent([String: WrapNote.Remembered].self, forKey: .summarised)) ?? [:]
        setup = (try? c.decodeIfPresent(SetupCheck.State.self, forKey: .setup)) ?? SetupCheck.State()
        agentsKnown = (try? c.decodeIfPresent(NewAgents.Known.self, forKey: .agentsKnown)) ?? [:]
        wrappedUp = try c.decodeIfPresent([String: Double].self, forKey: .wrappedUp) ?? [:]
        wrapNext = try c.decodeIfPresent([String: String].self, forKey: .wrapNext) ?? [:]
        agentVersions = try c.decodeIfPresent([String: String].self, forKey: .agentVersions) ?? [:]
        agentUpdates = try c.decodeIfPresent([String: [String]].self, forKey: .agentUpdates) ?? [:]
        deskAgents = try c.decodeIfPresent([String: [String]].self, forKey: .deskAgents) ?? [:]
        choicesRead = try c.decodeIfPresent([String: String].self, forKey: .choicesRead) ?? [:]
        tabLayout = (try? c.decodeIfPresent(TabLayout.self, forKey: .tabLayout)) ?? TabLayout()
        lastDesk = try c.decodeIfPresent(String.self, forKey: .lastDesk)
        confirmStart = try c.decodeIfPresent(Bool.self, forKey: .confirmStart) ?? true
        readyOnTop = try c.decodeIfPresent(Bool.self, forKey: .readyOnTop) ?? true
        keepDesksRunning = try c.decodeIfPresent(Bool.self, forKey: .keepDesksRunning) ?? false
        runningDesks = try c.decodeIfPresent([String].self, forKey: .runningDesks) ?? []
        notifyDesks = try c.decodeIfPresent(Bool.self, forKey: .notifyDesks) ?? true
        fixCommands = try c.decodeIfPresent(Bool.self, forKey: .fixCommands) ?? true
        modelHints = try c.decodeIfPresent(Bool.self, forKey: .modelHints) ?? false
        activityShown = try c.decodeIfPresent(Bool.self, forKey: .activityShown) ?? false
        inboxOn = try c.decodeIfPresent(Bool.self, forKey: .inboxOn) ?? false
        pushOn = try c.decodeIfPresent(Bool.self, forKey: .pushOn) ?? false
        watchPRs = try c.decodeIfPresent(Bool.self, forKey: .watchPRs) ?? false
        prDismissed = try c.decodeIfPresent([String: String].self, forKey: .prDismissed) ?? [:]
        compactRail = try c.decodeIfPresent(Bool.self, forKey: .compactRail) ?? true
        dripOn = try c.decodeIfPresent(Bool.self, forKey: .dripOn) ?? true
        assistantOn = try c.decodeIfPresent(Bool.self, forKey: .assistantOn) ?? false
        assistantKey = try c.decodeIfPresent(String.self, forKey: .assistantKey) ?? "option+space"
        assistantName = try c.decodeIfPresent(String.self, forKey: .assistantName) ?? "Soot"
        simple = try c.decodeIfPresent(Bool.self, forKey: .simple) ?? false
        memorySleep = try c.decodeIfPresent(Bool.self, forKey: .memorySleep) ?? false
        showHiddenFiles = try c.decodeIfPresent(Bool.self, forKey: .showHiddenFiles) ?? false
        startedDesks = try c.decodeIfPresent([String].self, forKey: .startedDesks)
        deskWindows = try c.decodeIfPresent([String: [Double]].self, forKey: .deskWindows) ?? [:]
        memoryLeftovers = try c.decodeIfPresent(Bool.self, forKey: .memoryLeftovers) ?? false
        reviewMessages = try c.decodeIfPresent([String].self, forKey: .reviewMessages) ?? []
        heldRelays = try c.decodeIfPresent([RelayReview.Held].self, forKey: .heldRelays) ?? []
    }

    public static var path: String { NSString(string: "~/.config/coldfall/ui.json").expandingTildeInPath }

    public static func load() -> UIState {
        guard let d = FileManager.default.contents(atPath: path),
              let s = try? JSONDecoder().decode(UIState.self, from: d) else { return UIState() }
        return s
    }
    public static func markSeenWelcome() {
        var s = UIState.load(); s.seenWelcome = true; s.save()
    }

    public func save() {
        let dir = (UIState.path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: URL(fileURLWithPath: UIState.path))
    }
}

