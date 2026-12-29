# Project Coldfall: notes for coding agents

A macOS app for running persistent AI agents ("desks") side by side across
vendors. Swift and AppKit, built with SwiftPM, terminal from SwiftTerm.

## Layout

- `app/Sources/ColdfallCore`: pure logic. **Foundation only.** CI fails the
  build if it imports AppKit, SwiftUI, UIKit, PDFKit or SwiftTerm. Anything
  with a real way to go wrong (parsing, ranking, ordering, limits) lives here
  so it can be tested.
- `app/Sources/Coldfall`: the app. `main.swift` only starts it. `Controller.swift` holds the
  Controller's state; its methods are extensions in `Controller+<Part>.swift` (Launch, Desks,
  DeskList, Grid, Cards, Remote and so on; Snapshot and SelfTests hold the flags below). Put new
  methods in the part they belong to, not in `Controller.swift`.
- `app/Sources/ColdfallCLI`: `coldfall-cli`.
- `app/Sources/ColdfallTests`: `coldfall-test`, a plain executable with
  `check` and `eq`. Not XCTest, so it runs on any toolchain.

## Build, test, look

```sh
cd app
swift build -c release
./.build/release/coldfall-test
./.build/release/Coldfall --snapshot /tmp/shot.png            # render the window, start nothing
./.build/release/Coldfall --snapshot /tmp/shot.png --palette hub   # plus quick open
./.build/release/Coldfall --snapshot /tmp/shot.png --palette ">stop" --waiting   # quick open as a command palette
./.build/release/Coldfall --snapshot /tmp/shot.png --desks demo.toml  # made-up desks, not the real ones
./.build/release/Coldfall --snapshot /tmp/shot.png --reader-hidden    # as if the reader were toggled off
./.build/release/Coldfall --snapshot /tmp/shot.png --settings Desks   # plus Settings on a tab, to shot-settings.png
./.build/release/Coldfall --snapshot /tmp/shot.png --settings Desks --settings-desk docs   # with that desk picked in the list
./.build/release/Coldfall --snapshot /tmp/shot.png --inventory hub    # plus a desk's What This Desk Has, to shot-inventory.png
./.build/release/Coldfall --snapshot /tmp/shot.png --welcome none     # plus Welcome as a Mac with no agent CLI sees it
./.build/release/Coldfall --snapshot /tmp/shot.png --welcome multi --welcome-step 2   # Welcome's first-desk step for a made-up profile
                                                               # (builder, multi, one, local, unused, chat); --welcome-create
                                                               # then presses Create: only in a throwaway HOME
./.build/release/Coldfall --snapshot /tmp/shot.png --show-hidden      # the rail with hidden desks listed
./.build/release/Coldfall --snapshot /tmp/shot.png --live             # the rail with Keep Active Groups on Top
./.build/release/Coldfall --snapshot /tmp/shot.png --simple           # the simple window: desk list and desk, nothing else
./.build/release/Coldfall --snapshot /tmp/shot.png --desks-on-top --meter-hidden   # for public pictures: no real usage numbers
./.build/release/Coldfall --snapshot /tmp/shot.png --offer copilot    # the rail offering a desk for a new agent
./.build/release/Coldfall --snapshot /tmp/shot.png --waiting          # the launch screen: a desk shown, not started
./.build/release/Coldfall --snapshot /tmp/shot.png --budget-demo      # the rail with desks near and over a made-up budget
./.build/release/Coldfall --snapshot /tmp/shot.png --prompt-helper    # plus the Write a prompt window, to shot-prompt.png
./.build/release/Coldfall --snapshot /tmp/shot.png --pin docs         # the rail with that desk pinned to the top
./.build/release/Coldfall --snapshot /tmp/shot.png --waiting --restore hub,work   # the launch screen offering desks back
./.build/release/Coldfall --snapshot /tmp/shot.png --quit-prompt hub,work  # the quit question, to shot-quit.png
./.build/release/Coldfall --snapshot /tmp/shot.png --blocked api      # the rail with that desk stopped on a question
./.build/release/Coldfall --snapshot /tmp/shot.png --terminal out.txt --peek   # that desk peeked at, to shot-peek.png
./.build/release/Coldfall --snapshot /tmp/shot.png --terminal out.txt --split  # that desk as two pane cards
./.build/release/Coldfall --snapshot /tmp/shot.png --terminal out.txt --beside api   # that desk with another next to it
./.build/release/Coldfall --snapshot /tmp/shot.png --terminal out.txt --beside api,docs,review   # several, as a grid
./.build/release/Coldfall --snapshot /tmp/shot.png --terminal out.txt --feed   # Needs You with that desk's question, to shot-feed.png
./.build/release/Coldfall --snapshot /tmp/shot.png --schedules        # the Schedules window with made-up ones, to shot-schedules.png
./.build/release/Coldfall --snapshot /tmp/shot.png --conversations    # the Conversations window with made-up ones, to shot-conversations.png
./.build/release/Coldfall --snapshot /tmp/shot.png --changes          # the Changes window with a made-up diff, to shot-changes.png
./.build/release/Coldfall --snapshot /tmp/shot.png --asleep docs       # that desk put to sleep (the moon on its row)
./.build/release/Coldfall --snapshot /tmp/shot.png --update-demo docs  # that desk on an older agent build ("out of date")
./.build/release/Coldfall --snapshot /tmp/shot.png --remote-demo api,docs   # those desks on another machine, the last offline
./.build/release/Coldfall --snapshot /tmp/shot.png --by-priority      # the Desks section by priority instead of by group
./.build/release/Coldfall --snapshot /tmp/shot.png --all-desks        # the Desks section as every desk by name
./.build/release/Coldfall --snapshot /tmp/shot.png --settings Agents --settings-at "ssh hosts" --tailnet status.json   # a tab scrolled to a heading, with made-up Tailscale machines
./.build/release/Coldfall --snapshot /tmp/shot.png --drip             # Drip in each mood in a stand-in notch, to shot-drip.png, and his cards, to shot-dripcards.png (a snapshot never shows the real one)
../scripts/build-app.sh                                        # ~/Applications/Project Coldfall.app, or dist/ while that one runs
../scripts/install-app.sh                                      # dist/'s build into ~/Applications, once Coldfall has quit
../scripts/release-zip.sh                                      # the zip a GitHub release ships
../scripts/release.sh X.Y.Z "summary"                          # the whole release (see below)
```

`scripts/release.sh X.Y.Z "summary"` is the whole release: the CI checks, the soak test, the release
commit and tag, push and wait for CI, the zip, the GitHub release, checking the download, and deploying
the site. `--dry-run` changes nothing; `--skip-soak` skips the ten-minute soak. It never restarts
Coldfall, and it builds the app in `dist/`, never over the copy in ~/Applications. Only with the person's go-ahead for that release.

Nothing replaces the app's files while Coldfall or a held desk's `coldfall-holder` runs from them: after a swap like that
(2026-11-29) a running desk's programs were refused on the local network ("No route to host") until the desk restarted.
`scripts/install-app.sh` is the one place that swaps it, and refuses while either runs.

A release zip always comes from `scripts/release-zip.sh`, never a hand-made
zip of the local bundle. The local bundle carries the builder's home path (in
Info.plist and in debug symbols) and a personal signing certificate; the
script strips all of it and refuses to finish if any home path is left.

`--usage [tab]` snapshots the usage window on a tab (Plans, This week,
Where it went), to shot-usage.png.

`coldfall-cli checkup` prints how this Mac uses AI and a suggested start (see `Checkup` in the core: counts, dates and the `cwd`
field only, never a conversation's text); `--share` is the version without names. Its tests build a made-up home.

`coldfall-cli memory` prints the Mac's memory as the meter reads it (see `MacMemory` in the core: sysctl, host VM
statistics and one `ps`, no admin rights) and the biggest apps. `--memory-demo` snapshots the meter with made-up readings
plus the Memory window to shot-memory.png; with `--terminal out.txt --feed`, Needs You with the memory card. What a desk
started is remembered by pid and start time (`Leftovers`), so a stopped desk's emulator can be named and ended; never
try Stop What It Started, Sleep or the self-healing switches against real desks.

`coldfall-cli limits` prints each vendor's quota as the meter reads it; `--refresh` first asks `agy usage --json` and
Codex's app-server (`account/rateLimits/read`; see `QuotaProbe` in the core), as the app does every ten minutes. Codex
stopped writing quota into its session logs in 2026-11. Neither costs a token; never call anything that redeems a credit.

`coldfall-cli helpers <desk>` prints a Claude desk's helper agents as its pane shows them (see `Helpers` in the core: the
desk's session from `~/.claude/sessions/<pid>.json`, named after the desk; each helper's file under
`<session>/subagents/`, read from where the last pass stopped). `--counts` leaves out tasks and steps.
`--terminal out.txt --helpers-demo` snapshots the pane's button and the window, to shot-helpers.png.
Activity (`ActivityView`; its values are `ActivityModel` in the core) shows in the reader's column while
`ui.activityShown`: Needs You items with a prompt's answers as buttons (through the same `answer(desk:with:)`),
desks working, helpers on any Claude desk, quota. `--activity` snapshots the window with it; `--activity-demo`
renders it with made-up desks to shot-activity.png.

`coldfall-cli summaries` prints how often each running Claude desk's conversation was summarised this week, which
puts "wrap up?" on its row from five up (see `WrapNote` in the core: a file's first read starts a week back, later ones
read what it gained). `--wrap-demo api,docs` snapshots the note. Never try Wrap Up on a real desk: it types into it.

Wrap Up & Stop (see `WrapUp` in the core) types a request with a one-time code and stops the desk only when its reply, read from
the conversation's record, ends with `WRAPPED UP <code>: next step`; `STAY OPEN <code>: why`, silence or anything else leaves it running
with a notice. `--wrapping-demo api,docs` snapshots both rows, `--stop-prompt api` the question, to shot-stop.png. `--wrap-selftest a,b`
(a throwaway home with stand-in agents that write `~/.claude/sessions/<pid>.json` and a transcript) runs it for real and quits (with a desk called `stay`, it also checks that a stop clears "stayed open" and leaves a reminder).

`coldfall-cli close [desk]` is Wrap Up & Stop by asking (see `CloseDesk` in the core: a desk may close itself, only the desks in
`close_from`, the hub by default, may close another; the person's own terminal may close any). Try it only with stand-in agents in a
throwaway home, under desk names nobody has, and export `HOME` and `CFFIXED_USER_HOME` in that home's `.zshenv`: without
the second, a `coldfall-cli` run inside a stand-in desk talks to the real Coldfall (2026-12-27: it opened a real desk).

The update window names the held desks a relaunch cuts off from the home network and can restart them once they're quiet
(see `LocalNetwork.canRestart`); `--update-prompt api,docs` snapshots it, to shot-update.png.

Asking the yeti (see `Assistant` in the core, `AssistantPanel` in the app) runs `claude --print` as one kept process, read only by its
arguments: test any change to them for real with made-up files, since a deny rule can look right and not match. `coldfall-cli assistant "q"`
asks from a terminal (it uses the person's Claude plan). `--assistant-demo` snapshots the panel, to shot-assistant.png, and
`--assistant-selftest "q"` runs it in a throwaway home with a stand-in `claude` on PATH. His settings are `assistant.md` and `assistant.json`.

Soot (called Drip until 0.3.91, and still in the code) has his pictures in `assets/drip/*.webp`, compiled in as `DripArt.swift` by `scripts/drip-art.sh` (run it after changing one). His cards
(see `DripCards` in the core) offer answers only when all of a question can be read there. `--drip-selftest a,b` (a throwaway home with
stand-in agents, on a Mac with a notch) points at him without moving the real pointer, answers from a card and quits.

`coldfall-cli setup` prints what the Claude setup check finds (see `SetupCheck` in the core: settings files, hooks, memory
index, the week's summaries, and the release notes Claude Code keeps in `~/.claude/cache/changelog.md`; it only reads).
`--since 2.1.340` adds the notes after that version, `--desk` prints what Copy for a Desk copies. In the app it is off
until turned on. `--terminal out.txt --feed --feed-setup` snapshots its card with made-up findings.

`coldfall-cli tokenomics` prints where the week's tokens went, the same
reading the usage window shows; `--usage` snapshots that window.

`coldfall-cli reopen [desk]` prints each Claude desk's conversation size, when
it was last used, and whether opening it would ask about starting fresh.

`coldfall-cli versions` prints each agent's version as the update notice reads it;
`--agent-news` snapshots the rail with a made-up update. `versions --read` adds the version a
desk's choices were last read on (see `PromptCheck` in the core), and `--terminal out.txt --feed
--feed-unread` snapshots Needs You with a card saying a version hasn't been read from yet.

`coldfall-cli notify --from <desk> "message"` puts up that desk's notice (see `Notice` in the core): Needs You,
the phone page and a Mac banner, and a phone notification in fixed words. `--terminal out.txt --feed --feed-notice`
snapshots Needs You with a made-up one. Try it only in a throwaway home.

`coldfall-cli update` is Update and relaunch without the button (see `UpdateAsk` in the core; `--check` only looks, `--status` says how
the last one ended). It is still a relaunch: only with the person's go-ahead for that update. Try it with a throwaway copy of the bundle
that has its own identifier, executable name, `LSEnvironment` home and `DWSourceRoot`, since the app is reopened by `open`.

`coldfall-cli show <file>` puts a file in the reader without bringing Coldfall forward (see `ShowFile` in the core); Finder and `open` hand
Markdown over the same way (`CFBundleDocumentTypes` in `scripts/build-app.sh`, never in Coldfall Desks' copy).

`coldfall-cli restart <desk>…` restarts desks once they're idle (see `RestartDesk` in the core). Only when the person asks, and a timer the
agent set inside its conversation may not survive it. Try it only with stand-in agents in a throwaway home.

`coldfall-cli decide --from <desk> "question" --option "answer :: why" …` puts up a decision with answers to press (see `Decision` in the
core, `Controller+Decisions.swift` in the app); `--feed-decision ask|confirm|sending` with `--terminal out.txt --feed` snapshots its cards.
`--decide-selftest <desk>` (a throwaway home, questions asked from outside with the CLI) does the presses for real and quits.

`coldfall-cli keep --from <desk> "rule" --said "their words"` asks to keep a correction (see `KeptRules` in the core): a decision with a rule
in it, kept in `rules.md` beside desks.toml and handed to a desk by a SessionStart hook (`coldfall-cli rules [<desk>|on|off]`, off until
turned on). `--feed-keep` with `--terminal out.txt --feed` snapshots the card; `--keep-selftest <desk>` answers one for real in a throwaway
home. Never turn it on or keep a rule in the real home from a test.

`coldfall-cli attach <desk>` shows a held desk in the terminal it runs in, beside Coldfall's own (see `Holder.Driver`
in the core: the agent draws for whichever terminal typed last; `Ctrl-\` leaves). It needs a real terminal: try it with a short
throwaway `COLDFALL_HOLDER_DIR`, `coldfall-holder attach` and the CLI each in a pty from a script, never against a real desk.

A desk can have messages from other desks held for review (right-click, Review Messages From Other Desks; see
`RelayReview` in the core): `send`, `ask` and `wake` then exit 5 and the message waits in Needs You to approve, edit or
drop. `--terminal out.txt --feed --feed-relay` snapshots that card. `coldfall-cli edit-guard [on|off]` is the hook that
warns a desk before it edits a file another desk just changed, or one in a folder another desk owns (`owners.toml`
beside `desks.toml`; see `EditGuard`; its tests run the script in a temp folder with `PATH=/usr/bin:/bin`, as a hook may get).
Try neither against real desks.

A desk with `host = "<ssh host>"` runs on that machine through ssh and tmux (see `RemoteDesk` in the core; its tests run
the generated command through a stand-in `ssh` that runs the remote part locally). `--remote-demo a,b` snapshots the rail
with those desks on another machine, the last one offline. `coldfall-cli remote setup|status <host>` sets up and checks such
a machine (see `RemoteHelper`: the done hook there, its signals.log followed over ssh, transcripts mirrored with rsync
`--append`, since the Mac's openrsync has no `--append-verify`). Its tests use a stand-in ssh that pins a throwaway HOME.
Never point a test at a real host's desks.

`coldfall-hub` (Sources/ColdfallHub) serves the phone page from an always-on machine: its own tmux desks (`TmuxDesks`)
plus the Mac's, forwarded with `Inbox.hubProof`; settings in `~/.config/coldfall/hub.json`. Try it in throwaway homes
with BOTH `HOME` and `CFFIXED_USER_HOME` set (else it reads the real ~/.config/coldfall), `COLDFALL_INBOX_TEST_PORT` set
(it then listens on 127.0.0.1 only), a stand-in `tmux` on PATH, and a throwaway Coldfall as the "Mac" on another test port. `scripts/hub-install.sh` builds and
installs it on the Linux machine (systemd user service); `coldfall-cli remote hub <host>` points it at this Mac.

Claude sourcing (see `Sourcing` in the core, `SourcingUI.swift` in the app): an owner posts tasks as GitHub issues labelled
`claude-sourcing` (right-click a desk, Post a Task); a contributor follows the repository (`coldfall-cli source follow owner/repo`
or the Desks menu), takes a task from Needs You (a comment on the issue, a copy under ~/Code/claude-sourcing, a fork where they
can't push, a branch, a desk with the task typed but not sent), and sends it back as a pull request marked `Claude-sourced`;
the owner's Needs You shows it to open or merge. Everything goes through the person's own `gh`, every ten minutes at most, and
every post asks first. Settings live in `sourcing.json` beside desks.toml. `--terminal out.txt --feed --feed-sourcing`
snapshots the cards. Its tests take and send back against local bare repositories through a stand-in `gh`: never point a
test at a real repository on GitHub, and never post, comment or merge from a test.

The reader edits text files (see `ReaderEdit` in the core: what can be edited, what saving does when the file changed on
disk, Return and Tab indentation, New File names, which editor Open in Editor picks, never a file's default app).
`--open <file> --reader-edit` snapshots a file in the editor with a change not saved.

A shell pane offers a fix when a command fails (see `CommandFix` in the core): Coldfall's shells start with
`ZDOTDIR` at `~/.local/share/coldfall/shell/zsh`, whose `.zshenv` hands ZDOTDIR back, reads the person's own
`.zshenv` and adds a hook that writes OSC 7502 after a failure; the app reads what the command printed off the
screen and shows the fix in grey for Tab. Its tests run the hook in a real zsh with a made-up home.
`--terminal out.txt --split --fix-demo "git status"` snapshots the hint; `COLDFALL_FIX_DEBUG=1` prints each
failure and fix. To try it live, give a throwaway desk a mistyped `command`.

A desk's `model` (see `DeskModel` in the core) reaches Claude as `--model`, the one setting that beats an agent
file's `model:` line (`ANTHROPIC_MODEL` does not); a desk with its own command gets `COLDFALL_CLAUDE_MODEL`.
`--usage "Where it went"` snapshots the big-model list with Use Sonnet; it reads the real week, so keep it private.

An agent file with no desk yet gets a card (see `NewAgents` in the core: names are listed every minute, a file is opened only when new);
`--terminal out.txt --feed --feed-agent` snapshots Needs You with a made-up one.

Pull request cards (see `PRWatch` in the core) come from your own `gh` every five minutes while Settings has them on;
`--terminal out.txt --feed --feed-pr` snapshots Needs You with a made-up one.

Shortcuts actions live in `Coldfall/Intents.swift`. Shortcuts finds them through `Metadata.appintents`, which
`scripts/build-app.sh` makes with Xcode's `appintentsmetadataprocessor` from the constants the compiler writes
(`-emit-const-values` in Package.swift); without Xcode the bundle just has none. Logic for them goes in the core.

`coldfall-cli wake <desk> --from <desk> "message"` starts a desk that is off, asks it and puts it back (see
`Wake` in the core). Try it only in a throwaway home with stand-in agents (a desk whose `command` is a small
script that reads a line and prints a reply), never against real desks.

`coldfall-cli menu [desk]` prints a desk's right-click menu as data. A
context menu cannot be captured in an offscreen snapshot, so its order,
wording and tone are checked there and in the core's tests.

A held desk answers to Coldfall Desks (`ColdfallKeeper`; see `Keeper` in the core), a windowless app with Coldfall's own identifier that
starts every holder and outlives updates: macOS lets a desk's programs on the home network only while what they answer to runs (see
`LocalNetwork`: tried 2026-12-20 and 12-28). It ships in Contents/Helpers and runs from a copy under holders/keeper. Without it (a bare
build, an ad hoc signature) a desk answers to the Coldfall that started it, and one that has quit cuts it off for good. Such a
desk gets a crossed-out Wi-Fi and Restart Desk; `--cutoff-demo <desk>` snapshots the mark.

`COLDFALL_SNAPSHOT_DEBUG=1` prints measured frames with a snapshot.

A bare build (`.build/release/Coldfall`) runs without a Dock icon (see `DockIcon` in the core): started from a desk's
shell it shares that desk's process group, and the Dock kept a stale "exec" icon for as long as the desk ran.
`COLDFALL_DOCK=1` gives it one.

`scripts/soak.py` runs the built app for a while in a throwaway home (stand-in desks opened through
`coldfall-cli open`, Activity showing, a fake Claude conversation of about 150MB and its helper growing every second) and fails if memory
grows after warm-up, the status file goes 5 seconds without a write, or CPU stays high. Run it (10 minutes
is the default) before a release that touches anything periodic: timers, scans, watchers, the activity tick.
It never touches a running Coldfall.

`scripts/upgrade-check.py` starts the built app from settings five older versions wrote (`scripts/upgrade/`), as someone who skipped
releases would, and fails if a desk or a setting is lost; `release.sh` runs it. A setting dropped on purpose is named in its `DROPPED`.
`scripts/send-check.py` sends messages through the phone's own route to real Claude Code desks (throwaway home, made-up key, a server that
isn't there: nothing is spent) and checks Claude was sent them, not just that they were typed. `release.sh` runs it; run it after changing how
anything is typed into a desk, and after a Claude Code update. Half a minute.
After a release that changes what's stored, `scripts/upgrade-record.py vX.Y.Z` adds that version (it builds the tag; a few minutes).

The Family Connector (a separate app) is read over its socket as agent
`coldfall`; see `Connector` in the core. Never point Coldfall at the real one
to test: run the Connector repo's `connector-fixture` (made-up people) and set
`CONNECTOR_SOCKET` to its socket and `CONNECTOR_TOKEN=fixture-token-coldfall`.
Then `--terminal out.txt --feed --connector` snapshots Needs You with its cards,
`coldfall-test` with `COLDFALL_TEST_CONNECTOR=<socket>` (and
`COLDFALL_TEST_CONNECTOR_PID`) also runs against it, and
`COLDFALL_CONNECTOR_DEBUG=1` makes a live run print each change (counts only).

A snapshot never asks Tailscale which machines exist (their names are private);
`--tailnet file.json` gives it a made-up `tailscale status --json` instead.

For a live picture of several desks, run the built binary in a throwaway home
with stand-in agents and `--beside docs,review` (it presses Start on the launch
screen, then opens those beside the first); `COLDFALL_WINDOW=1480x860` sets the
window's size.

Ghostty's terminal is a second engine beside SwiftTerm, chosen in Settings
(General, Terminal; SwiftTerm is the default). `scripts/ghostty-kit.sh` builds
the library into `app/Vendor/` (needs Zig and Apple's Metal toolchain).
`scripts/build-app.sh` links it whenever the library is there, so release
builds carry it; a plain `swift build` does not unless you say
`COLDFALL_GHOSTTY=1 swift build -c release`, and CI never does. Code for it is
under `#if COLDFALL_GHOSTTY`, not `canImport`. `COLDFALL_TERMINAL=ghostty`
overrides the setting for one run. With the library linked, `./.build/release/Coldfall --ghostty-demo` opens one Ghostty
terminal in a window, with no desks. `--ghostty-held <program>` runs that program
as a held desk drawn by Ghostty and prints its state as it changes (set
`COLDFALL_HOLDER_DIR` to a short throwaway folder first); with
`COLDFALL_GHOSTTY_SELFTEST=1` it answers the program's question and quits.

`--live --tab-groups` snapshots the tab row with two made-up tab groups, one folded (see `TabLayout`
in the core). `./.build/release/Coldfall --tabs-selftest api,docs` (same rules as the grid self-test
below) starts those beside the desk on screen, then moves tabs by drags through the tab bar's own drag
code (to the front, into a group, out of it), printing the row after each step, and quits.

`./.build/release/Coldfall --grid-selftest api,docs` (never with `--snapshot`, and
only in a throwaway home with stand-in agents) starts the desk on screen, opens
those beside it, then goes to one, replaces one, drags one onto another and takes
two off, printing what is on screen after each step, and quits.

Each start and exit of the app is one line in `~/.local/share/coldfall/exit.log`
(a quit and its answer, the last window closing, or a signal and who sent it);
a held desk's end is in `holders/holders.log`. Read these first when someone
says Coldfall "crashed" and there is no crash report.

Held desks (see `Holder` in the core) run through `coldfall-holder`, which
ships beside the app. To try one end to end without touching a running
Coldfall, run the built `Coldfall` binary directly with `HOME` and
`CFFIXED_USER_HOME` pointing at a throwaway folder (short: socket paths must fit
in 104 bytes), set `COLDFALL_UPDATE_URL` to a dead local address so it never
counts as an install, open a desk with `coldfall-cli open`, kill that Coldfall,
and check `coldfall-cli holders` with the same environment. If you are
running inside a held desk yourself, also `unset COLDFALL_HOLDER_DIR`: a held
desk's environment carries the real holders folder, and a throwaway Coldfall
that inherits it shares that folder with the real one.

The inbox (see `Inbox` in the core) can be tried the same way with `"inboxOn":true`
in the throwaway ui.json: curl `http://127.0.0.1:47101/?t=<inbox-token>` (127.0.0.1 has its own port, 47101,
which `tailscale serve` points at; the Tailscale address is on 47100) for the
cookie, then the `/api/*` routes with `X-Coldfall: 1` on POSTs. A Mac can't reach
its own Tailscale address, so the tailnet side is only checkable from another device.
The page lives in `web/phone` (`page.html`, `style.css`, `js/*.js` joined in order, the service worker and the small pages);
`scripts/phone-page.sh` compiles it into `InboxPage.swift`, which is never edited by hand (CI runs it with `--check`). After any change run
`PLAYWRIGHT=<a playwright-core folder> node scripts/phone-test.mjs`: real use in Safari's engine at an iPhone's size against a made-up Mac
(slow, busy, failing, away). Chrome alone misses Safari's lost taps. Never redraw anything under a finger or between letters (`whenFree`, `swap`).
The page is also an app for a phone's Home Screen (`/manifest.webmanifest`, `/sw.js`, `/icon-512.png`)
and takes notification subscriptions (`/api/push/*`; see `WebPush` in the core). The phone's chat view reads each desk's transcript (see `Chat` in the core; `coldfall-cli chat <desk> --roles` checks
the reader on a real desk without printing the conversation). What goes wrong on the phone page (errors, failed or slow requests, stalls, reloads) and problem reports written on it
land in `~/.local/share/coldfall/phone/` (see `PhoneLog` in the core): `coldfall-cli phone-log` reads them, `--trouble` without
the page's comings and goings, `--reports` only what the person wrote. Read it first when someone says the phone app is misbehaving. `COLDFALL_INBOX_TEST_PORT=47199` makes a
throwaway Coldfall's inbox listen on 127.0.0.1 at that port only, so it can run beside a real one. A headless Chrome
with a throwaway `--user-data-dir` pointed at `http://localhost:47101/?t=<inbox-token>` runs the
page's script for real (`--dump-dom`, `--screenshot`). Never subscribe a real device or send a
notification from a test: that calls Apple's or Google's service. `COLDFALL_PUSH_DEBUG=1` prints how
each send went (kind, whose service, its answer). `--settings General --settings-at "inbox for your
phone" --inbox-https demo.example.ts.net` snapshots Settings as if Tailscale served the inbox over
HTTPS (add `--inbox-funnel` for the warning); a snapshot never asks Tailscale.

Themes live in the core (`Themes`: every colour as hex, tested for contrast) and the app turns them into colours
(`Theme`); `--settings Appearance` snapshots the picker. Snapshots take their theme from the real desks.toml, not from `--desks`. To see
another mode, point `CFFIXED_USER_HOME` and `HOME` at a throwaway folder holding
`.config/coldfall/desks.toml` with `[theme] mode = "light"`.

## Rules

- **Never quit or relaunch a running Project Coldfall.** The person you are
  working for is probably running you inside it, so quitting it ends the
  conversation. Use `--snapshot` to see UI changes, build the bundle, and ask
  them to relaunch.
- **Render and look before calling UI work done.** Take a snapshot and read
  the image. A clean build proves nothing about layout.
- **Check CI after every push** (`gh run list --limit 1`). Run the CI steps
  locally first: build, test, the core import guard, and the privacy guard.
- **Assert on scripted edits.** A search-and-replace that matches nothing
  fails silently. Check the match count is exactly one.
- **Tests go in the core.** If logic you need to test sits in the app target,
  move it to ColdfallCore.
- **Nothing private in the repo.** CI rejects committed paths under a real
  home directory. Test fixtures use neutral paths such as `/srv/demo`.
- Tests must not write to the real `~/.local/share/coldfall` or
  `~/.config/coldfall`. Point the overridable roots at a temp directory.
- **Nothing periodic reads a whole file or overlaps itself.** Coldfall runs for days next to
  conversations that reach hundreds of megabytes. Work on a timer reads only what a file gained
  (`LineTail` in the core), and background work started by a timer doesn't start again while the
  last run is going. A pass that outlasted its interval once piled up until Coldfall reached about
  100GB and macOS ended it.
- Record user-visible changes under **Unreleased** in `CHANGELOG.md`.
