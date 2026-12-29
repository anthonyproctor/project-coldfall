# Changelog

What changed in each release, newest first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Anything under **Unreleased** is on
`main` and arrives in the next release. In the app, **Project Coldfall ▸ What's New**
opens this file.

## [Unreleased]

### Added

- **Markdown files can open in Coldfall.** Finder's Open With now offers Coldfall for `.md` files, and they show in the reader of the
  Coldfall that's running, without taking the keys from what you're typing. It doesn't make itself the default. A desk can put any file
  there with `coldfall-cli show <file>`, which doesn't bring Coldfall forward either.
- **Restart a desk by asking.** `coldfall-cli restart <desk>` restarts it once it's idle: not working, not waiting on you, nothing half
  typed, no helper or command of its own still running, and quiet for two minutes. It picks its conversation up again, and it works with
  the Mac locked. A desk may restart itself, desks that let it close them, and any desk when it has `can_update`.
- **Keep a correction, so you only make it once.** When you correct a Claude desk, it can ask in Needs You or on the phone page whether to
  keep that as a rule: for itself, for every desk, or just this time. Coldfall keeps the rules, not the agent. They're in one file you can
  read and change (Desks, Rules You Kept), and a desk gets its own each time it starts and after its conversation is summarised. One you
  turn down isn't asked about again. Off until you turn it on in Settings, Agents. Desks ask with `coldfall-cli keep`.
- **Update Coldfall without being at the Mac.** `coldfall-cli update` does what Update and relaunch does, even with the screen locked, so
  you can have it done from your phone. It never ends a desk: if one wouldn't keep running, or a file isn't saved, it says so and changes
  nothing, and a build that fails leaves Coldfall as it was. A desk can do it only if you add `can_update = true` to its entry in
  `desks.toml`. For a Coldfall built from source.
- **Desks can ask you for a decision.** Instead of a wall of text, a card in Needs You with one question, the facts behind it and two to
  four answers, the desk's pick first. Press one and the desk is told, with a moment to undo. An answer that sends something or spends
  money shows exactly what will happen before a second press. If the desk asks something else meanwhile, a press on the old card does
  nothing. The same cards are on the phone page, and a phone with notifications on gets one. Desks ask with `coldfall-cli decide`.
- **An update no longer cuts desks off from your home network.** macOS lets a desk reach a TV, a Pi or a printer only while the app that
  started it is open, so every update left running desks blocked until each was restarted. A small background app, Coldfall Desks, now
  starts them and stays while Coldfall updates, quits or crashes. It counts as Coldfall, so it asks for nothing new, and it leaves when
  no desk needs it. Desks already running need one more restart to move over. Only in a build signed with a certificate
  (`scripts/make-signing-cert.sh`); others work as before.

### Fixed

- **Messages sent to a Claude desk arrive.** A line of 64 characters or more, sent from the phone, by another desk or by a decision card,
  could sit in Claude's box without being sent, while the phone said Sent: Claude Code took the Enter for part of a paste.
- **A desk that just started takes messages.** For its first minute Coldfall could say someone was typing in it when nobody was.
- **The phone says when a message wasn't picked up** instead of leaving "Sent" under it.
- **The reader shows the tab you're on.** With several files open in a narrow reader, the newest tab could be cut off at the edge.
- **The phone page takes what you type, and Send sends.** In Safari a tap on Send could do nothing: it closed the keyboard, the button was
  redrawn under your finger, and the tap was lost. The message box could also vanish for a moment while a desk was busy, taking the
  keyboard and the next letters with it. Nothing is redrawn under a finger or between letters now.
- **The phone page keeps your words.** A message that couldn't be sent no longer replaces what you've typed since, moving to another desk
  right after sending no longer erases your next draft, and half a message is still there when you reopen the app.
- **The phone page is steadier.** A slow connection no longer shows messages twice, an opened row stays open while a desk works, a card
  shows up while you're inside a desk, and a photo gets a minute on a slow connection.
- **A card stays in sight on the Mac.** A desk's question or reminder now shows in the bar at the bottom and on the desk's row until you
  deal with it. It used to be a banner, gone in seconds.
- **Safer phone page.** Answering a decision through an always-on machine asks for Face ID like any other answer. Coldfall names and dates
  each question itself, a Face ID file it can't read still means Face ID is needed, the Mac tells you when a phone is added, and a big
  upload from someone without your link is refused at once.
- **A desk whose script calls it something else can ask and remind.** `decide` and `notify` now know a desk by its conversation's title too
  (`conversation` in `desks.toml`), where they used to say there was no such desk.

## [0.3.96] - 2026-12-28

Desks can leave you reminders again, and Settings and themes behave.

### Fixed

- **Desks can leave you reminders again.** Since 0.3.94 Coldfall refused every one (`coldfall-cli notify`), so a desk that needed you
  to click something could only say so in its own window.
- **Editing a plain terminal desk in Settings no longer turns it into a Claude desk.** The runtime menu had no **shell**, so a desk like
  the one Coldfall starts with showed a blank runtime, and changing only its folder saved it as Claude. The menu has it now, and a
  runtime written by hand in `desks.toml` is shown and kept too.
- **Save to desks.toml saves what you typed.** It used to drop anything not first put in the list with **Add / Update**, and close.
- **Renaming a desk in Settings renames it.** A new name used to add a second desk and leave the first. It now asks which you meant, and a
  rename keeps the desk's agent, model and the rest, and carries on if it's running, even if its folder changed too.
- **A long path in Settings scrolls as you type.** It used to wrap onto a second line that couldn't be seen, so the end of it seemed to vanish.
- **The phone page on an always-on machine doesn't type into a question.** `coldfall-hub` now checks a desk's screen right before it sends
  your message, as the Mac always has, and refuses if the desk is waiting on an answer, since Enter could have answered it. Answer keys
  are pressed only while a question is up. This is only for desks that run on that machine; your Mac's own desks were never affected.
- **The reader changes with the theme.** Picking another theme, or the Mac switching between light and dark, repainted everything but
  the reader and Activity, which kept the old background until Coldfall was reopened, so text could end up dark on dark. Both change at once
  now, in the reader's own window too, and a file you're reading or editing stays where it was.
- **Nord and Solarized read properly on System.** They are dark only, but by day their windows took the Mac's dark text, so Settings was
  dark on dark. Settings, Usage and Welcome also change their background now if the Mac switches while they're open.

## [0.3.95] - 2026-12-28

Fixes from a contributor's review: a failed agent run is never saved as an answer, and removing Coldfall leaves nothing behind in Claude's settings.

### Fixed

- **Removing Coldfall's files takes the edit guard out of Claude's settings.** It used to delete the guard's script and leave its two
  hooks behind, so Claude Code tried to run a missing command around every edit, in every session. Both come out now, in each Claude
  account, with your own hooks left alone, and the question says so before you confirm.
- **A failed run is no longer saved as the agent's answer.** Agent mail and fan out never looked at how the agent's program ended, so
  "not signed in" could go into the thread under the agent's name and be sent along with every later question, and a fan-out slice that
  only printed an error counted as answered and went into the merge. Now a run that exits with an error, runs out of time, or prints
  nothing where its answer should be has failed, even when it reports success, as Antigravity does when a tool needs a permission.
  What it printed goes in the thread as a note from Coldfall that no agent is ever sent. A failed slice shows a red cross and the
  reason, is left out of the merge, and is named when the run finishes. Threads written before this keep whatever was saved in them.
- **Fan out asks agents that can't be held to read-only not to change anything.** Agent mail has always told an agent with no
  read-only setting of its own (Antigravity, Copilot, Grok, Ollama) not to edit, delete, commit or push. Fan out didn't, though it
  starts several of them at once in your project's folders. Every slice and the merge now say it, and the Fan out window says, as
  agent mail does, when read-only is only asked for and not enforced. Claude and Codex were never affected: their own settings stop them.

## [0.3.94] - 2026-12-28

Close a desk by asking, from the Mac or your phone, and updates say what they do to running desks.

### Added

- **Close a desk by asking.** Tell a desk "close yourself", on the Mac or from the Claude app on your phone, or tell your hub desk "close
  deals". It finishes its reply, saves its notes and stops once it confirms they're saved, as Wrap Up & Stop does; if something has to
  keep running it stays open and says why. A desk that's working, waiting on your answer or half typed into isn't touched. The command
  is `coldfall-cli close [desk]`. Only the hub may close other desks; `close_from` in a desk's entry changes that.
- **Updating says what it does to running desks.** They keep running, but macOS cuts them off from devices on your home network until
  they're restarted. The update window names them and can restart each one afterwards, once it's quiet with nothing running in
  the background.

## [0.3.93] - 2026-12-27

Coldfall offers a fresh start for a conversation that keeps filling up.

### Changed

- Opening a desk you haven't used for an hour now also offers a fresh start when its conversation was summarised five or more times in the
  last week you used it. Before, only its size counted, and a conversation looks small right after each summary.

## [0.3.92] - 2026-12-27

Ask Soot, the yeti in the notch, from any app, and a new agent now asks for a desk.

### Fixed

- Coldfall no longer quits when a small panel closes while its main window is hidden or minimized.

### Added

- A new agent asks for a desk. When an agent file appears in a folder your desks work in, Needs You and Activity show it with **Add Desk**
  and **Not Now**. Agents that were already there, or that a desk's own script starts, aren't asked about.
- The yeti has a name: Soot (he was Drip). You can call him something else in Settings, Agents.
- Ask Soot. Press Option Space in any app, type a question, and the answer comes up at the top of the screen you're on, without
  bringing Coldfall forward. He looks in your desks and their notes, and in the calendar, mail and files your Claude account is
  connected to: "when's my call with Dana, and what do I need?", "docs, eta?". Off until you turn it on in Settings, Agents.
- He can only look. He is started with no way to send, write or change anything, and key files are closed to him. Each question
  uses your Claude plan, nothing is saved, and he forgets the conversation after ten quiet minutes. You can
  tell him about yourself in a file of your own.

## [0.3.91] - 2026-12-27

A question settled without you no longer says it needs you

### Fixed

- A desk no longer goes on saying it needs you after a background helper's question was settled without you. Coldfall goes
  by Claude's own word for whether it is waiting, and announces a question only once it has stayed up for six seconds.

## [0.3.90] - 2026-12-26

Drip is a black yeti, and your desks drop down when you point at him

### Changed

- Drip is a small black abominable snowman now, with horns and one crooked fang. He stomps about while desks work, throws his arms up
  when one finishes, and hangs from the notch by his hands when one is waiting on you.
- Point at him and your desks drop down as cards: what waits on you first, then what just finished, reminders, and desks at
  work. Click one to go there, or answer a question on its card. Answers show only when the whole question and its command
  fit on the card, never for a file edit, and are sent only while the desk still asks it.

## [0.3.89] - 2026-12-26

Scrolling in a desk no longer counts as writing in it

### Fixed

- Scrolling, clicking or moving the mouse in a desk no longer counts as writing a message. For a minute after, Wrap Up &
  Stop refused with "You're writing in hub", and messages to that desk were held. Page Up, Page Down and text typed and then deleted don't
  count either.
- Wrap Up & Stop has a way past that question: Wrap Up Anyway, for when you can see the box is empty.

## [0.3.88] - 2026-12-26

Reminders that look like reminders, and Activity cards that open the right place

### Changed

- A note a desk leaves you (`coldfall-cli notify`) shows as "Reminder from hub", under Reminders in Activity, rather than as
  a desk that needs you. It still stays when the desk is stopped, until you dismiss it or a day passes.
- Activity's cards can be dismissed there, and their main button goes straight to what the card is about: Open Memory, Open
  Pull Request, Review Message.
- A desk that left a reminder and is working shows under Working too.
- "Stayed open" after Wrap Up & Stop goes away once you stop that desk.

## [0.3.87] - 2026-12-26

Wrap Up & Stop in one click

### Changed

- **Wrap Up & Stop is one click.** The desk is asked to save its decisions, open items and next step, and Coldfall stops it
  once the desk confirms its notes are saved. Before, it asked you to check the desk and click again after six quiet
  seconds. You stay where you are, and the desk's row says "wrapping up…". If something should keep running, a save
  failed or the desk never confirms, it stays open and Needs You says why. Sending it anything else keeps it open too.
- Opening a wrapped-up desk says what comes next, and Start Fresh types it in for you to send.
- Every Claude desk with a conversation on this Mac offers it, not only those with a big one.

## [0.3.86] - 2026-12-24

Security fixes, less kept in memory, and a check of your Claude setup

A review of the whole app for security, leaks and wrong results.

### Security

- A suggested fix in a shell pane can no longer press Return or hide part of itself. Text printed in a pane could pose
  as a failed command and offer a "fix" that ran something when you pressed Tab. Suggestions are now one plain command
  you can read in full, or nothing.
- Messages sent to a desk (from another desk, the phone, Shortcuts or a Claude sourcing task) are typed as text only:
  escape sequences and control keys in them are dropped.
- The phone page on an always-on machine (`coldfall-hub`) no longer vouches for Face ID it didn't check, and starting a
  glasses session through it needs Face ID.
- Photos from the phone aren't saved through a link that leads out of the desk's folder, the phone page redirects only
  to itself, and the update link opens only this project's pages.

### Fixed

- A desk in its own window counts as on screen: it is no longer put to sleep after a wake or offered Sleep in Memory.
- Helpers show for renamed desks and for desks in their own window.
- Activity no longer offers Open Desk on cards that aren't about a desk.
- Renaming or removing a desk takes its marks and notes along, and turning off the fresh start question clears "wrap
  up?" at once. Restart Desk puts a desk's own window back where it was.
- The Claude setup check keeps what it found about conversations when no Claude desk is running.
- Less kept in memory over weeks: transcripts from past weeks, old usage entries, chat pages nobody came back for, and
  a network session for every update check. An agent that hangs when asked its version is ended.
- A Shortcut that ran out of time could crash Coldfall.

## [0.3.85] - 2026-12-24

A check of your Claude setup when Claude Code updates

### Added

- **Check my Claude setup when Claude Code updates** (Settings, Agents; off until you turn it on). When Claude Code
  updates, and once a day, Coldfall looks for things that quietly stopped working: a conversation limit or effort level
  that didn't move to a new model, desks being summarised only because they sat for an hour, hooks whose script isn't
  there, a memory index too long to load, conversations deleted after 30 days by default, and release notes about
  settings or hooks you use. What it finds is one card in Needs You, three things at most, with Copy for a Desk. It only
  reads files on your Mac: no tokens, nothing sent, nothing changed. `coldfall-cli setup` prints the same.

## [0.3.84] - 2026-12-24

A quiet wrap up note on desks whose conversation keeps filling up

### Added

- "wrap up?" beside a resting desk whose conversation has filled up and been summarised five or more times in a week.
  Desks that keep running through quits and updates are never reopened, so they were never offered a clean start.
  Right-click and choose Wrap Up for a Fresh Start: the desk saves its notes, you stop it, and opening it again offers
  a clean conversation. The note stays two days and comes back at most once a week. It follows the same switches as
  the question on reopening (Settings, Desks, and each desk's own). `coldfall-cli summaries` prints the counts.

## [0.3.83] - 2026-12-21

Update asks about unsaved edits instead of dropping them

### Fixed

- Updating asks about files edited in the reader and not saved, as quitting does. It used to drop the changes
  without a word. Cancel, and the new version waits, built, until you press Relaunch.

## [0.3.82] - 2026-12-21

Activity, helper agents, Antigravity and Codex quota, and safer answer buttons

0.3.81 was tagged but never released: a review found the first bugs below, and everything in it is here.

### Added

- Activity, in the right-hand column in place of the reader (View ▸ Show Activity or Reader, ⌥⌘A, or the new
  button beside the reader's): desks waiting on you with their answers as buttons, desks at work with what
  they're on and Open, helpers working on any desk, and each vendor's quota as cards. Opening a file brings the
  reader back.
- Watch a desk's helper agents work. When a Claude desk hands work to helpers (its subagents), its pane says
  "2 helpers working"; click it for a window listing each helper's kind, task and state, and every step the
  chosen one has taken, as it happens. `coldfall-cli helpers <desk>` prints the same.
- The usage meter shows Antigravity's quota (Gemini's weekly and five-hour limits) beside Claude's, asked of
  `agy usage --json` every ten minutes. It costs no tokens.

### Changed

- The usage window's Plans tab shows each vendor as a card: the 5-hour and long windows as thin bars
  (green, orange from 60%, red from 85%) with "Resets Fri 4:00 PM · 49% used" above each.

### Fixed

- Codex's quota was missing from the meter since mid-November: Codex stopped writing it into its session logs.
  Coldfall now asks Codex's app-server every ten minutes, and a 30-day window (the free plan) is labelled as
  one rather than as a week. `coldfall-cli limits --refresh` asks both straight away.
- An answer button in Needs You or Activity presses only while the desk still shows the same question. "Yes" is the
  same on every permission prompt, and a click just as one gave way to the next could have answered the wrong one.
- Restart Desk waits until the old desk has really gone, and puts the desk back where it was (beside others, in its
  own window, or off screen) without taking the keyboard.
- A helper sent on with more work after reporting back shows as working again, one that has gone quiet isn't called
  done, and the helpers window keeps up past 300 steps.
- Activity and the reader no longer end up in the column together, or leave it empty, when the reader has its own window.
- Asking Codex or Antigravity for its quota can't hang, or end Coldfall, when the program misbehaves.
- Opus 5.6 is priced as itself ($4 and $20 per million tokens) instead of as Opus 5.

## [0.3.80] - 2026-12-20

Desks cut off from the home network get a mark and Restart Desk

### Added

- A held desk started by a Coldfall that has since quit shows an amber crossed-out Wi-Fi beside its name.
  macOS stops such a desk's programs reaching devices on your home network (adb, a Pi, a printer) once the
  Coldfall that started it is gone, and a new Coldfall can't give that back. Right-click it and choose
  Restart Desk to start it again with the network back; it picks the conversation up.

### Changed

- A build stops if the "Project Coldfall Local" certificate is in the keychain but signing with it fails,
  instead of quietly signing ad hoc (which resets every privacy permission).

## [0.3.79] - 2026-12-20

Sonnet suggestions for big-model desks, off until you turn them on

### Added

- Settings ▸ General ▸ Usage: "Suggest desks that could run on Sonnet", off by default. On, the usage window's
  "Where it went" lists each Claude desk on Opus or Fable with what the same work would have cost on Sonnet,
  and a Use Sonnet button (Back to Default to undo). Coldfall can't tell routine work from hard work, so you
  pick; the switch takes effect the next time the desk starts. Off, nothing suggests a smaller model.
- A Claude desk's `model` now reaches Claude as `--model`, which beats an agent file's `model:` line. A desk
  with its own command gets it as `COLDFALL_CLAUDE_MODEL`, for the command to pass on.

### Fixed

- Prices for Sonnet 5.5 and Fable 5.2. Sonnet estimates used Sonnet 5's cache price, which made a switch from
  Opus 5.5 look like a 14% saving instead of about half.

## [0.3.78] - 2026-12-13

Test copies of Coldfall no longer leave an exec icon in the Dock

### Fixed

- A test copy of Coldfall run from a desk no longer leaves an "exec" icon in the Dock for as long as that desk runs.
  Only the installed app shows in the Dock now.

## [0.3.77] - 2026-12-09

A fix when a shell command fails, for Tab

### Added

- **A fix when a shell command fails.** Mistype `gti status`, `cd` into a folder spelled wrong, forget
  `mkdir -p`, run a script that isn't executable, or a command that needs `sudo`, and the likely fix shows
  in grey at the foot of the pane. **Tab** puts it on the line for you to check and run; any other key puts
  it away. git, gh and npm's own "did you mean" are used when they give one. Rules on this Mac only,
  nothing is sent. zsh, in shells started after this update. Settings ▸ General ▸ Shell turns it off.

## [0.3.76] - 2026-12-08

Drag a tab out into its own window; New File suggests a name

### Added

- **Drag a tab out of the window** to put its desk in a window of its own, where you let go (on the screen you
  dropped it on). Open in New Window and ⌘⇧O do the same.
- **New File suggests a name** from what your desks said lately: the newest file name mentioned that isn't in
  the folder yet, so when the desk teaching you says "now create orbit.py", the box offers `orbit.py` and **Tab**
  fills it in (Create with the box empty takes it too).

### Fixed

- A text box in a Coldfall question (New File, Rename, Follow a Project, Post a Task) now has the keyboard when
  the question opens.

## [0.3.75] - 2026-12-08

Edit files in the reader, New File, Open in Editor

### Added

- **Edit files in the reader.** **Edit** on a reader tab turns it into a small code editor: what you paste goes in
  exactly as copied, Return keeps the line's indentation (one step more after a `:` or an open bracket), Tab inserts
  four spaces (or a tab, in a file indented with tabs), and lines don't wrap, so Python's indentation reads true.
  The colours follow as you type. **⌘S** saves; **Done** goes back to reading. While you edit, the file isn't
  refreshed under you, and if a desk changes it meanwhile, saving asks: Compare (the default), Keep Mine or Take
  Theirs. Nothing is overwritten silently, and closing a tab or quitting with changes not saved asks first.
  Files that aren't plain UTF-8 text, are over 1 MB or have very long lines aren't edited here.
- **New File** (⌥⌘N, or the new-file button beside Explorer): a name like `orbit.py`, or `src/orbit.py`, in the
  folder of the desk on screen, opened in the editor.
- **Open in Editor** on a reader tab: the file in VS Code, Cursor, Zed, Sublime Text, BBEdit, Xcode or TextEdit,
  whichever is installed first; never the file's default app, which for a `.py` file runs it.

### Changed

- Comments show in green italics and strings in orange, as VS Code shows them; Python's triple-quoted strings are
  coloured too.

## [0.3.74] - 2026-12-08

Claude sourcing: your own Claude on someone's project, over GitHub, with the owner's review

### Added

- **Claude sourcing.** Like crowdsourcing, with each person's own Claude doing the work, and the owner deciding what
  lands. Right-click a desk on a GitHub project, **Post a Task for Claude Sourcing…**: it goes up as an issue labelled
  `claude-sourcing`. Anyone who follows the project (**Desks ▸ Follow a Project for Claude Sourcing…**, or
  `coldfall-cli source follow owner/repo`) sees its open tasks in Needs You. **Take It** says so on the issue, copies the
  project to `~/Code/claude-sourcing` (forking it first where they can't push), and opens a Claude desk there with the
  task typed in, for them to send. **Send Back as Proposal** pushes the branch and opens a pull request marked
  Claude-sourced; the owner's Needs You shows it, to open, merge or leave. Each person uses their own `gh` and their own
  plan, and every post asks first. A task someone has claimed (assigned, or their "Taking this one on" comment) stops
  showing to other followers. Following a project offers to watch it on GitHub too (`--watch` from the CLI), so new
  tasks reach you by GitHub's email and phone app while Coldfall is closed. Nobody needs an always-on machine: the
  tasks and proposals wait on GitHub, and Coldfall catches up when it next runs.

## [0.3.73] - 2026-12-08

Cmd-click file and folder names, desks in their own windows, hidden files, new desks in the priority list

### Added

- **A desk in its own window.** Right-click a desk or its tab, **Open in New Window** (or ⌘⇧O), and it moves
  to a window of its own, on your other screen if you have one, to watch beside another desk. It keeps running
  and reporting as before; its tab shows a small window mark and brings that window forward. Close the window
  (or ⌘⇧O in it, or Back to Main Window) and it returns to the main window. Coldfall remembers which desks were
  in their own windows, and where, and puts them back.
- **⌘-click a file name in a desk's terminal** to open it in the reader, as VS Code's terminal does:
  `main.py` from `ls`, `src/app.py:42` from a traceback or compiler (it opens at line 42), `~/notes/todo.md`.
  Names are looked up in the shell's own folder (after a `cd`), then the desk's. Only files that exist
  count; anything else is left to the terminal. Works in both terminal engines. A **folder's** name opens a
  shell there: the desk already working in that folder if there is one, else a new shell desk named after it.
- **Show Hidden Files** (⌘⇧., Finder's key; Desk menu): the explorer lists `.venv`, `.gitignore`,
  `.python-version` and the like, a little dimmer. `.git` is listed but doesn't open, and `.DS_Store` never shows.
- **New desks show in the priority list.** That list shows running desks only, so a desk just added to
  desks.toml was nowhere until it ran. A desk that has never started now sits under **New** until it does.

### Fixed

- A shell desk with no command of its own (New Shell Desk, ⌘N) started with "command not found: -l": desks
  weren't given `SHELL`. They are now, and the shell falls back to zsh without it.

## [0.3.72] - 2026-12-08

The window narrows again; desks on another machine; the phone hub for an always-on machine

### Added

- **Desks on another machine.** `host = "<ssh host>"` on a desk in desks.toml runs its agent on that machine
  (an always-on mini PC at home, say): Coldfall connects with ssh and keeps the agent in tmux there, so closing
  the desk, quitting Coldfall or closing the laptop only drops the connection, and opening it again from
  anywhere attaches to the same agent. `command` and `cwd` are then the host's. The row shows the host's name
  as a small tag where the memory usually goes, and turns it amber with "offline" when the host doesn't answer
  (checked every 30 seconds).
- **Remote desks report like local ones.** `coldfall-cli remote setup <host>` installs the done hook on that
  machine over ssh (its Claude settings kept as `settings.json.bak-coldfall` first). Coldfall then follows the
  machine's signal log over ssh, so a remote desk turns green or orange on its agent's word, with notifications
  and phone alerts, and copies the machine's Claude conversations for those desks into
  `~/.local/share/coldfall/remote/` (only what grew, once a minute) so the phone's chat view and the usage
  numbers include them. `coldfall-cli remote status <host>` checks a machine: reachable, hook, tmux, rsync.
- **`coldfall-hub`, the phone page on an always-on machine** (in progress). It serves the same page from the mini
  PC: that machine's desks from their tmux sessions, plus the Mac's desks while the Mac answers, passed on to the
  Mac's own page with a proof only the Mac's key can make, so Face ID asked once counts for both. The list shows
  every desk with a small tag for its machine. With `"push": true` in its hub.json it notifies phones subscribed
  to it when any desk, either machine's, starts needing you or finishes; the chat view works for the mini PC's
  desks from their transcripts there. Setup: `scripts/hub-install.sh` on the mini PC builds it and keeps it
  running as a user service; `coldfall-cli remote hub <host> [--push]` on the Mac gives it the Mac's address and
  key and prints the link to open once on the phone. Not yet tried on Linux itself (that needs Swift on the mini
  PC; swift-crypto is added for Linux only).

### Fixed

- The window can be made narrower again. The usage line at the bottom, the pace warning and the Mac's
  memory refused to shorten, so a long week held the window at about 1600 points wide; they now end in
  "…" (hover for the whole line).

## [0.3.71] - 2026-12-07

Memory creep fixed; edit warnings and folder owners; review for desk-to-desk messages

### Fixed

- **Coldfall's slow memory growth.** Every time a desk changed a file, the file tree under the desk list was
  reloaded whole, and each reload leaves AppKit's little disclosure buttons behind (one per folder row). A
  Coldfall running for a day held about 4,000 of them, with their gesture recognizers and observers. The tree
  now reloads only a folder whose listing changed (a file added, removed or renamed), which most agent edits
  aren't. 100 edits left 600 buttons behind before and none now. Folders you have open stay open, too.
- The ten-minute soak test's "growth" was each desk's 2,000-line scrollback filling up after the warm-up
  mark, then stopping: bounded, not a leak.

### Added

- **Warn a desk before it edits a file another desk just changed** (Settings, Agents; off until you turn it on).
  Most desks can share one folder, so two agents could work on the same file and the second quietly undo the
  first. With this on, a Claude desk about to edit a file another desk changed in the last half hour is stopped
  once, with a note naming that desk and asking it to look at what changed first; its next try goes through.
  A small hook writes one line per edit to a file on this Mac and sends nothing anywhere. `coldfall-cli
  edit-guard [on|off]` does the same from a terminal. The idea is Agent Hub's file claims, made lighter.
- **Folder owners** for the same warning: `~/.config/coldfall/owners.toml` lists which desk owns which folder
  (`"<folder>" = "<desk>, <desk>"`). Another desk editing a file there is told once for that file, then let
  through. Handing a folder to another desk is changing its line; nothing moves.
- **Review messages from other desks** (right-click a desk). A message another desk sends it with
  `coldfall-cli send`, `ask` or `wake` waits in Needs You, to approve, edit or drop, with a banner; the sender
  is told it's held (exit code 5) and not to send it again. Approving one for a desk that isn't running starts
  the desk and types it in once the agent is up. Messages you send yourself go straight in. The idea is Agent
  Hub's "review before relay".

## [0.3.70] - 2026-12-06

No file can freeze the window with a very long line

### Fixed

- A file with a very long line can no longer freeze the window. On 2026-12-05 a desk rewrote a 1 MB JSON file
  that was all one line; the reader opened it, as it does any file an agent writes, and laying out that line
  held Coldfall for over a minute until it was forced to quit. Lines are now cut at 2,000 characters with a note
  saying so, and a file an agent writes that needs cutting isn't opened by itself (click it in the files list to
  see it). The same file now opens in about a second.

## [0.3.69] - 2026-12-02

Out of date: desks still on an older agent build say so

### Added

- A desk whose agent is an older build than the one installed says **out of date** beside its name while it rests,
  and its tooltip names both versions. An agent updates itself on disk, but a running desk keeps the build it
  started on until it is restarted: a day after Claude Code 2.1.334 (with fixes for MCP servers burning CPU and
  memory) was installed, most running desks were still on 2.1.332, and nothing said so. Checked with the Mac's
  memory reading every 15 seconds, from where each desk's agent program runs; Claude Code and Codex, whose
  versions sit in their paths. Stop the desk and click it to start it again on the new build.

## [0.3.68] - 2026-11-30

The Mac's memory on the meter, with fixes and self-healing

### Added
- The Mac's memory on the meter: how much is free, how full swap is, and Chrome's total across all its helpers. It's quiet while things are fine, orange when memory is getting tight and red when the Mac is almost out. With the meter hidden, its button takes the colour instead.
- A Memory window, opened from that reading, listing who is using memory by desk (everything each desk started, emulators and test browsers included) and by app. Each line has buttons: Stop What It Started ends the programs a desk's agent ran and keeps the agent and its conversation; Sleep puts the desk to sleep; Quit asks an app to quit, as ⌘Q would. Each asks first before ending anything.
- When the Mac is almost out, a card in Needs You names the biggest user and offers those buttons.
- Two switches in Settings, Agents, both off unless you turn them on. After three minutes almost out, Coldfall can put idle, finished desks to sleep (biggest first, never a working, asking or on-screen desk) and end what a stopped desk left running (an emulator or browser that outlived it). It takes one step a minute and says what it did.
- `coldfall-cli memory` prints the Mac's memory as the meter reads it, and the biggest apps.

## [0.3.67] - 2026-11-30

Group colours you can tell apart

### Changed
- Group colours in the sidebar are easier to tell apart. Each group gets its own colour from a brighter set, with the first few far apart (orange, green, purple, pink, teal). Before, two groups could get the same colour or two close greens. A new group takes the next colour, and the others keep theirs.

## [0.3.66] - 2026-11-29

Builds and updates never replace the app while it runs

### Fixed
- Rebuilding or updating no longer replaces the app's files while Coldfall is running from them. Doing that could leave a running desk's programs refused on the local network ("No route to host") until the desk was restarted. A build made while Coldfall runs now waits in `dist/`, and Update and relaunch puts it in place after Coldfall has quit.

## [0.3.65] - 2026-11-29

Releases retry their network steps

### Changed
- Releases ride out a dropped connection: the push, the CI wait, publishing, the download check and the site deploy each try again before giving up, and say what to run by hand if they still can't finish. Nothing in the app changed.

## [0.3.64] - 2026-11-29

Show All Side by Side and Show Only This Desk

### Added

- **Show All Side by Side** and **Show Only This Desk**, at the top of a tab's
  right-click menu and in the Desks menu (⌥⌘A and ⌥⌘1). The first puts the tabs
  in your tab row on screen at once, left to right, six at most, always with the
  one you right-clicked; the menu says when some are left out ("6 of 9 tabs").
  The second goes back to one screen, that desk. Nothing stops: desks taken off
  the screen keep running as tabs.

## [0.3.63] - 2026-11-28

Glasses sessions and the Even G2 glasses' app

### Added

- **Glasses sessions, for talking to desks hands-free.** On the phone page,
  **Start a glasses session** asks for Face ID and shows a one-time code (good
  for a minute) that the glasses' app types in. For up to an hour it can send to
  desks marked `glasses = true` in desks.toml, and read their replies; it can't
  answer a question or a permission prompt, start or stop a desk, or anything
  else. **End it** stops it early. `/glasses` is a plain page for the glasses'
  app; each send is a line in `~/.local/share/coldfall/phone/glasses.log`, never
  the words. It needs Face ID set up for the phone first. `/glasses/` is the app
  for Even Realities G2 glasses: the same session, with the latest reply drawn on
  the lens; it carries Even's Even Hub SDK (MIT).

## [0.3.62] - 2026-11-27

The simple window: the desk list and the desk, nothing else

### Added

- **The simple window** (View ▸ Simple Window). Just your desks and the one
  you're in: no tabs, groups, file explorer, reader, usage meter or layout
  buttons. The desk list shows every desk with a **New desk** row, which
  opens Welcome's first-desk step to add one. Welcome offers it to someone new
  to agents, ticked when the check-up suggests it. Your settings for each part
  are kept for when you switch back.

## [0.3.61] - 2026-11-27

New two-step Welcome from a check-up of how you use AI; coldfall-cli checkup

### Added

- **A new Welcome, in two steps.** First, how you use AI today: the tools you
  use and how much, what you've built on them, and a summary to copy and
  share (counts only). Then your first desk, made for how you work: a folder
  you already use, the agents you've built (you choose which), or a new job in
  its own folder. One is ticked to start, instead of a desk for every tool
  installed, all in your home folder. Without an agent tool yet, it asks which
  plan you pay for and shows only that tool's install step.
- **`coldfall-cli checkup`: how you use AI, before setting anything up.** It
  looks at which agent tools are installed and which you actually use (how
  often, in how many folders), what you've built on top (custom agents,
  skills, commands, MCP servers, instruction files), chat apps, editor add-ons
  and local models. From that it gives a profile and a suggested start: a few
  desks, never one per installed tool, and none for tools you haven't used in
  two months. It only counts and dates things, and never opens a
  conversation's text. `--share` makes a version with counts only, no folder,
  agent or desk names, and copies it to send.

## [0.3.60] - 2026-11-27

Phone: a send can't turn into a stop, and dictated text sends

### Fixed

- **Sending from the phone no longer stops the agent by mistake.** The send
  button turns into a stop button while an agent works, and a quick second tap
  could land on it and end the turn you had just started. Stop now waits a few
  seconds after a send, and ignores a tap in the moment it appears.
- **Dictated messages send.** Voice to text can fill the message box without
  telling the page, so the button stayed a stop button, or did nothing. A tap
  now goes by what's in the box, so words there are sent, never thrown away by
  a stop.
- The phone log notes each send and stop (how long, never the words), so a
  repeat like this shows up there.

## [0.3.59] - 2026-11-27

Phone page reports its own trouble; Report a problem

### Added

- **Report a problem from the phone.** The phone page now keeps a short note of
  what goes wrong on it: its own errors, requests that failed or were slow,
  moments it stopped running, and reloads. It sends that to the Mac on its own.
  **Report a problem** (in a desk's ••• or at the foot of the desk list) sends
  what you write, and a screenshot if you add one, along with it.
  `coldfall-cli phone-log` reads it all on the Mac. Only the page's own words go,
  never what a desk said, and they stay on the Mac.

## [0.3.58] - 2026-11-27

Links work on the phone

### Fixed

- **Links work on the phone.** A web address an agent writes out in full, or one on
  the Screen tab, is now a link you can tap, not just text. Only http and https
  addresses become links.

## [0.3.57] - 2026-11-26

The phone page updates itself after Coldfall does

### Added

- The phone page updates itself. After Coldfall is updated, a page left open on your phone notices and reloads on its own; if you're in the middle of a message it keeps it and shows a Reload bar instead.

## [0.3.56] - 2026-11-26

Your phone as a chat with each desk, themes you pick by looking, attach from any terminal, and Shortcuts

### Changed

- Themes, chosen by looking: Settings ▸ Appearance shows each as a small picture and applies it as you click, to the window, every terminal and the phone page at once. New: *Graphite* (near-black graphite, no colour accent; after the Carbone theme for Claude by Julien Design Craft, MIT) and *Carbon* (IBM's Carbon Design System, Gray 100 and Gray 10, Apache 2.0; drawn in IBM Plex Mono when installed), each light and dark. Light, dark or follow the Mac sits beside them, and the terminal font applies on Return.
- A desk's screen keeps 2000 lines to scroll back through instead of 500, in the app and from the phone.

### Added

- `coldfall-cli attach <desk>`: a desk kept running by Coldfall, in any terminal you're in, including an SSH session from another machine. Coldfall's window keeps showing it; type in either, and the agent draws for whichever you typed in last. `Ctrl-\` leaves and the desk carries on. A desk kept running from an earlier version can be watched this way, and typed into once it's restarted.
- Shortcuts and Siri: *Ask a Desk* (and get its answer back), *Send to a Desk*, *Open a Desk*, *Start a Desk* and *What Needs Me*. "What needs me in Project Coldfall" works with Siri.
- The phone page, redone to work like the Claude app. A Claude or Codex desk opens to its conversation, read from its transcript (the last part first, more as you scroll up): your messages in bubbles, its answers formatted with code, lists and tables, tools folded into one line, a spark and a timer while it works, and a question as a card with its choices. *Screen* shows the live terminal. The message box sits on the keyboard, attaches photos with **+** (saved in the desk's folder under `.coldfall-photos`, which git ignores), shows the desk's model, and turns into a stop button while the agent works. The header shows how full its context is. Desks are in a drawer (a sidebar on an iPad), running ones first with pinned on top, the rest by group, with search, filters and the Mac's sort orders; a desk's ••• starts, stops (after asking) or pins it. Requests time out and say so instead of freezing the page.
- `coldfall-cli chat <desk>` prints a desk's conversation as the phone shows it.
- *Tell me when a desk's pull request fails a check* (Settings, Agents), off by default: every five minutes Coldfall asks your own `gh` about each running desk's branch, and a failing check or a review asking for changes becomes a card in Needs You and a banner, with *Send Failing Checks* and *Open Pull Request*. Dismissed, a card stays away until a new commit fails or a review asks again.

## [0.3.55] - 2026-11-26

A desk can ask for you when it needs something only you can do.

### Added

- `coldfall-cli notify --from <desk> "…"`: a desk can ask for you in its own words when it needs something only you can do, such as an Allow dialog, a permission prompt or a sign-in. It shows in Needs You with a Dismiss button and at the top of the phone page, the Dock badge counts it, and the Mac shows a banner. A phone that gets notifications hears only "A desk needs you", once you have walked away, as for a desk's own question. `--clear` takes it down; `--list` prints what is up. One notice per desk, gone after a day.

## [0.3.54] - 2026-11-26

Face ID before answering from your phone, and Coldfall keeps working in the background.

### Added
- **Face ID before answering from your phone.** Press **Set Up a Phone** in
  Settings (General), open the inbox on the phone over its https link within
  five minutes, and tap **Set up Face ID**. The phone keeps a passkey for the
  inbox, and from then on answering a question, sending a message or starting a
  desk from a phone asks for Face ID first; one covers the next five minutes.
  The link on its own can no longer act on a desk. A phone can only be added
  while the Mac has pairing open, and **Forget Phones** turns it off.
- **A notification when Coldfall's memory passes 2GB**, as well as the line in
  exit.log, saying a quit and reopen frees it (held desks carry on).
- **`scripts/release.sh`**: the whole release as one script, checks and soak
  test included.

### Changed
- **The inbox's 127.0.0.1 side has its own port, 47101**, which `tailscale
  serve` now points at (Settings shows the new command). Sharing one port
  between two addresses needed port sharing, which another account on the Mac
  could have used to listen beside Coldfall.

### Fixed
- **`coldfall-cli` no longer says Coldfall isn't running when it's only in the
  background.** macOS slows the timers of a background app (App Nap), and
  Coldfall's status for `coldfall-cli` went up to 16 seconds between updates,
  past the 15 the CLI allowed. Coldfall now opts out of App Nap while it runs
  (the Mac still sleeps), and the CLI takes a late status from a Coldfall that
  is still running as running for up to 90 seconds.

## [0.3.53] - 2026-11-26

Coldfall stays small. It no longer grows until the Mac runs out of memory, and
it does less while it runs. Also: the inbox as an app on your phone, tabs you
can move and group, and a security pass on the inbox.

### Added
- **The inbox as an app on your phone.** Put the inbox behind Tailscale's own
  HTTPS (Settings, General, shows the one command to run; Coldfall never runs
  it), open the new https link on the phone and add it to the Home Screen. It
  then opens from its own icon, full screen, and says "can't reach your Mac"
  instead of a browser error when the Mac is asleep or Tailscale is off. Still
  only your own devices, still only with the secret. If the app is opened
  without the secret (a new link, a fresh install), it asks you to paste it
  instead of showing a dead end.
- **Notifications on your phone** when a desk needs you or finishes
  (Settings, General, *Notify my phone…*; off by default, and each phone turns
  it on for itself from the inbox). They go out only once the Mac has gone
  untouched for two minutes, so not while you're sitting at it, and a desk
  that finished just before you walked off is still told. A notification says
  "A desk needs you" or "A desk is done", never which desk or why; tapping it
  opens that desk, and the icon carries a count. *Send a test* on the phone
  checks the whole path and says how the service answered.
- **Needs You says when an agent's version is new to it.** Coldfall reads a
  waiting desk's choices off its screen, and a vendor's update can change how
  they are drawn. It now notes which version of its agent each desk was
  started on, and which version it last read choices from, on your Mac. When
  a desk is waiting and its choices can't be read, the card (and the phone
  inbox) says so if Coldfall has no record of reading that version, for
  example "Coldfall hasn't read choices from Claude Code 2.1.330 yet (it last
  did on 2.1.280)". A question asked in words has no choices to read, so on a
  version already read from the line stays as it was. `coldfall-cli versions
  --read` lists each agent's installed version beside the one last read from.
- **A security policy.** `SECURITY.md` says how to report a hole privately,
  what counts and what doesn't.
- **Tabs you can move, and group.** Drag a tab along the row and it stays
  where you put it; a desk started later turns up beside its neighbour from
  the desk list. Right-click a tab for *Add to New Tab Group…*: the group
  gets a coloured label in front of its tabs and a line of that colour along
  the top of each. Click the label to fold the group's tabs away (the desk on
  screen and any desk that needs you stay out), right-click it to rename,
  recolour or ungroup. Drop a tab between two of a group's tabs, or onto the
  group at either end, and it joins; drag it off the end and it leaves. Tab
  groups are about the tab row only: a desk's group in the desk list is
  untouched, and so is desks.toml.

### Fixed
- **Coldfall no longer grows until the Mac runs out of memory.** The usage meter
  read each Claude conversation changed this week from the start, every two
  minutes, and with a busy desk's file in the hundreds of megabytes one pass
  took longer than the gap between passes. They piled up; on one Mac Coldfall
  reached about 100GB in half a day and macOS ended it, which also made
  `coldfall-cli` say Coldfall wasn't running while it was still open but too
  starved to answer. Now one pass runs at a time, each reads only what a
  conversation gained since the last, and only the lines that carry usage are
  parsed.
- **Lighter all round.** The same "read only what's new" now covers the usage
  window's breakdown, Codex's usage and Codex's quota (which was read on the
  main thread on every desk switch). The desk list no longer redraws rows whose
  look hasn't changed (every desk printing anything was restyled three times a
  second), the Dock badge is set only when it changes, the memory reading runs
  one at a time and half as often while Coldfall is in the background, settings
  aren't saved every half minute for nothing, the file viewer reloads once per
  burst of writes, and Drip draws no frames nobody can see.
- **Removing a running desk ends it.** It used to keep running with no row and
  no Stop, and a held one ran on past quitting until the Mac restarted.
- **Things that were never let go of:** every Needs You card ever drawn (each
  card held itself), the Needs You timer after closing it with its close
  button (it read desks every 0.7s for the rest of the day), and what Coldfall
  kept for a desk after it was removed or renamed (a renamed desk could also
  notify again for a question already announced).
- **Logs that grew for good** (held desks, wake, schedule runs) are trimmed at
  launch.
- **Coldfall notes its own memory** in exit.log at 1GB and each doubling, and
  the next launch says when the last run stopped without a word.
- **A desk that was answered somewhere else no longer keeps saying "needs
  you".** The mark came off only for an answer typed into the desk, or when
  the turn ended. A question answered another way (from Claude's own app on a
  phone, by a click, or by Claude's auto mode allowing the thing itself) left
  the desk orange while it worked, sometimes for minutes. For Claude desks,
  Coldfall now reads the end of the conversation Claude keeps on this Mac:
  once Claude has replied after the question, and no choices are left on the
  desk's screen, the mark comes off within a few seconds. Other agents are
  as before.

### Changed
- An agent's update is noticed when a desk starts, not only when Coldfall
  launches, so a Coldfall left open for days still says "updated to…".
- The inbox also answers to this Mac's Tailscale name, not only its address.
- The inbox gives a phone its icon and Home Screen details without the
  secret. They say only "Coldfall"; everything else still needs it.

### Security
- The README's "What Coldfall sends" now covers phone notifications.
- Notifications are the first thing Coldfall sends anywhere on its own. They
  go only to the notification services of the browser makers (Apple, Google,
  Mozilla, Microsoft); a subscription pointing anywhere else is refused. The
  message is encrypted for the one phone (RFC 8291), so the service sees when,
  not what. The sender's contact in each request is the project's site, the
  same for every copy of Coldfall, never anything of yours.
- A request that reached the inbox through Tailscale Funnel (Tailscale's
  public kind of serving) is refused, with or without the secret, and Settings
  warns if Funnel is on for the inbox.
- Over HTTPS the inbox's cookie is marked so it never travels any other way.
- Serving over Tailscale's HTTPS puts this Mac's Tailscale name on public
  certificate record. Settings says so beside the command.

## [0.3.52] - 2026-11-20

One desk can wake another.

### Added
- **`coldfall-cli wake <desk> --from <desk> "message"`**: one desk reaching
  another that isn't running. The desk starts (picking up its last
  conversation where Coldfall can, and the result says whether it resumed or
  started fresh), gets the message marked as coming from another desk, works
  until it's done or needs you, and its reply is printed. A desk that was off
  goes back to sleep afterwards; one that was already running, or that someone
  has started using, is left alone; one that stops on a question is left
  running and you're told as for any desk. Exit 0 done, 2 needs you, 3 still
  working, 4 not allowed.
- **Who may wake a desk** is the desk's own setting in desks.toml:
  `wake_from = ["hub", "billing"]`. A desk that says nothing takes wakes only
  from the hub. A desk is woken at most 6 times an hour (`wake_per_hour`), one
  wake at a time, and a desk that was itself woken can't wake another in the
  same run unless that desk sets `wake_chain = true`. Every wake, and every
  refusal, is one line in `~/.local/share/coldfall/wake/wake.log`: when, from,
  to, how it went. Never the message. Nothing about a woken desk's permissions
  changes: what would ask you still asks you.

## [0.3.51] - 2026-11-16

Drip, where you can see it.

### Fixed
- **Drip can be seen.** The notch is a hole in the screen, so Drip, drawn
  inside it, never showed. It now lives in a black wing that carries the notch
  on to the right along the menu bar: it roams there while desks work, tucking
  into the notch at the end, and hangs below it as an amber drop when a desk
  needs you. It also stays when Coldfall is hidden or minimized, and clicking
  it brings Coldfall back.

## [0.3.50] - 2026-11-16

Drip in the notch, the Family Connector in Needs You, and memory back on the rail.

### Added
- **Drip, in the notch (beta).** On a Mac with a notch, a small blob lives
  beside the camera and shows what your desks are doing: it drifts about while
  one is mid-answer, hops when one finishes, hangs down out of the notch in
  amber when one is waiting on a question, and sleeps when nothing is going on.
  Click it to go to the desk it's reacting to. Turn it off in Settings, Agents
  (Show Drip in the notch).
- **The Family Connector in Needs You.** When the Family Connector app runs on
  this Mac and has let Coldfall in (in Connector: Settings, Agents on this Mac),
  what's waiting there shows in Needs You under its own heading, with a
  "from family" count in the bottom bar: questions to you, drafts waiting for
  your press, and answers you haven't seen. **Draft with Desk…** types a short
  request into a running desk, unsent, naming the question's id; the desk reads
  the question itself through Connector, so the other person's words are never
  pasted into a prompt. **Review and Send…** opens Connector's own Send window.
  **Ask Through Family Connector…** (Desk menu) puts a question in Connector's
  outbox. Coldfall never sends, never stores any of it, and shows nothing when
  the Connector isn't there. A quick connect shows when it ends.
  `coldfall-cli connector` prints what's waiting, as counts and ids.

### Changed
- **Each running desk's memory is back on its row**, dim, before the time. It
  had moved into the tooltip when the rail went compact.

## [0.3.49] - 2026-11-14

Tailscale machines as desks.

### Added
- **Machines on your Tailscale network are offered as desks.** Settings, Agents,
  SSH hosts now lists them under the hosts from `~/.ssh/config`: each with its
  system and whether it is online. One click makes a desk that connects with
  ssh, as the user you are on this Mac (change that in the desk's command).
  Phones are left out, and so is a machine your ssh config already names, since
  that entry carries the user and the key. Coldfall only ever reads
  `tailscale status`; it changes nothing on your network. `coldfall-cli hosts`
  lists them too.

## [0.3.48] - 2026-11-14

Every running desk has a tab.

### Changed
- **Every running desk has a tab.** The tab row held only the running desks of the group
  you were in, so an agent running in another group had no tab and you had to go and find
  its group to get back to it. The row is now every running desk from every group, in the
  list's own order; the ones that don't fit are behind "+N" as before.
- **All desks puts the ones in use first.** Running desks lead, then the rest with the
  ones you used last on top, where Coldfall knows when that was (this run's visits, or the
  agent's last finished turn); the others follow by name. A desk moves between Running and
  Not running when it starts or stops, never while the pointer is over the list.

## [0.3.47] - 2026-11-13

Finding a desk: a list of all of them, and groups you can look into without leaving where you are.

### Added
- **All desks, by name.** The button beside "Desks" now steps through three lists: *By
  group*, *By priority*, and **All desks**: every desk you have, running or not, in
  alphabetical order with its group beside it. For finding one without remembering which
  group it is in. Also **Desks ▸ All Desks by Name**. Clicking a group goes back to *By
  group*.

### Changed
- **Clicking a group is a look, not a move.** The list shows that group's desks and the
  desk you are in stays on screen. Clicking a group used to take you to a desk in it,
  which took the one you were working in off the screen when all you wanted was to find
  another. The list goes back to following you when you go to a different desk.
  Double-click a group for the old behaviour: straight to the desk you used last in it.

## [0.3.46] - 2026-11-13

Right-click a tab.

### Added
- **Right-click a tab** for its desk's menu, the same one the desk has in the list: stop,
  rename, colour, pin, what it has, and the rest. For a desk that is on screen with
  others it starts with **Take Off Screen**. Control-click works too.

### Fixed
- The command palette offers a desk's own actions for a desk from another group that is
  on screen; it had them only for desks the list was showing.

## [0.3.45] - 2026-11-13

A fix for 0.3.43 and 0.3.44: the menu bar could not be rebuilt.

### Fixed
- **The menu bar could not be rebuilt (0.3.43 and 0.3.44).** The *Open Beside* submenu was
  kept between builds of the menu bar, and AppKit refuses a menu that already belongs to
  another item. Everything that rebuilds the bar stopped part-way: a change to desks.toml
  made by hand never showed in the running app, and renaming, adding, hiding or removing a
  desk left the menus stale. With some desk lists it also cut the launch short, so the
  start was missing from `exit.log` and the steps after it never ran. The submenu is now
  made fresh each time.

## [0.3.44] - 2026-11-13

Up to twelve desks side by side, and one alert per finished turn.

### Added
- **Up to twelve desks on screen.** *Open Beside* no longer stops at two: each desk you add
  takes a place in a grid (three in a row, then two rows, then three), every one a whole
  desk with its own card, colour and state.
- **Drag a desk by its header to move it.** Drop it on another desk on screen and the two
  change places.

### Changed
- **The list and the tabs act on the desk you are in.** With several desks on screen, the
  one you click has the keys, and the desk list, the tabs, the explorer and the meter
  follow it. Choosing a desk in the list or a tab replaces that one, wherever it sits; it
  used to always replace the left one. Choosing a desk that is already on screen goes to it.
- **Any desk can be taken off the screen**, not only the second: its close button, or
  **Desks ▸ Take Desk Off Screen** (⌥⌘W, was *Close Beside Desk*). The others stay where
  they are, and the list follows the desk that now has the keys.
- A narrow pane header keeps the desk's name and drops the folder and the split buttons.

### Fixed
- **One alert for one finished turn.** A desk that finished and then went on printing (a
  status line ticking, a background job reporting) read as working for a moment and as
  done again, and every return to done sounded or sent a banner: ten in under a minute
  for one answer. An alert now belongs to the agent's report, and the same report is
  announced once.
- With several desks on screen, none of them alerts while Coldfall is in front; only the
  one with the keys used to count as seen.

## [0.3.43] - 2026-11-13

Side by side across groups.

### Added
- **Desks ▸ Open Beside** lists every desk, whatever group the list is showing, running
  ones first and each with its group. The desk list shows one group at a time and clicking
  another group moves you to it, so a desk in a different group could only be put beside
  the one on screen by switching the list to By priority first.

### Changed
- **The desk beside has a tab.** The tab row showed only the running desks in the group of
  the desk on screen, so a desk opened beside it from another group had none. Both desks
  you are looking at are now in the row; clicking the second one's tab swaps the two, as
  clicking it in the list does.

## [0.3.42] - 2026-11-13

Held desks stand apart from Coldfall, so ending one can never end the other.

### Fixed
- **A held desk is no longer part of Coldfall's process tree.** Its holder used to start as
  a child of the app, so anything that ended that tree (a cleanup script that walks up from
  a tool server, a force quit) ended every held desk along with Coldfall. The holder now
  belongs to the system from the moment it starts.
- The holders' log names who asked a desk to end (the process and its program), noted when
  it connects rather than after it has gone.

## [0.3.41] - 2026-11-13

Ghostty's terminal as a choice, and a record of why Coldfall stopped.

### Added
- **Ghostty's terminal, as a choice.** **Settings ▸ General ▸ Terminal** switches desks you
  start from now on between the classic terminal (SwiftTerm, still the default) and Ghostty's,
  which is faster and draws more of what agents send. Everything else is the same: state
  marks, the reason beside a desk, Needs You, the phone inbox, colours, splits, side by side.
  A Ghostty desk always runs through Coldfall's holder (that is where its state comes from),
  so quitting asks whether to keep it running; a shell split beside it shows no activity
  mark. Desks already running keep the terminal they have.
- **Coldfall records why it stopped.** Each start and each exit is one line in
  `~/.local/share/coldfall/exit.log`: a quit and what you answered, the last window closing,
  or a signal and which process sent it. A held desk's end is recorded the same way in
  `holders/holders.log`. An app that is told to stop leaves no crash report, so until now
  "it just disappeared" had no answer.

### Fixed
- A desk opened from the CLI or the phone and then shown no longer keeps the size it had
  at that moment: it follows the window, and a desk opened beside it, like any other.
- A desk whose agent has exited (leaving a shell split) no longer goes on saying
  "needs you".

## [0.3.40] - 2026-11-13

Sleep idle desks, the last turn's diff, schedules, conversation search, and a calmer waiting queue.

### Added
- **Schedules** (**Desks ▸ Schedules…**): a prompt sent to a desk at a set time, on the days
  you name. Each can have a **precheck** (a command that must succeed, such as "are there
  new commits") and a **quota line** (skip when the vendor is past that much of its week).
  Schedules live in `schedules.json`, which the window opens with an example; the window
  shows each one's last run and has Run Now. A run is skipped, and says why, when the desk
  is asking something, being typed in, or not running. Nothing runs while Coldfall is
  closed: a time that passes then is recorded as missed, never run late.
- **The pull request and its checks, in Changes.** When the desk's branch has a pull request,
  the top of Changes says "PR #12 · 2 checks failing" (click to open it), and **Send Failing
  Checks to** the desk asks the agent to find the cause and fix it, without pushing. It asks
  your own `gh`, and only when you open or refresh Changes: no background calls to GitHub.
- **Conversations** (**Desks ▸ Conversations…**, ⇧⌘H): every conversation Claude Code and
  Codex have had in the desk's folder, with when, how big, and the first thing you asked.
  Type to search everything said in them. **Open in a Split** resumes one in a shell beside
  the desk; **Copy Command** gives you the vendor's resume command.
- **Fork Conversation in a Split** runs the vendor's own fork (Claude Code, Codex) beside
  the desk, so you can try something without disturbing the original.
- **Hand Off to Another Desk…** sends the end of a desk's screen to another running desk as
  history, for one that is out of context or out of quota. It says how much goes and that
  nothing is redacted, and asks first; the other agent is told to read it as history,
  check the folder, and change nothing yet.
- **Sleep idle desks.** **Settings ▸ Agents ▸ Idle desks** (off until you pick a time): a
  desk that has finished, been read, and sat untouched that long is put to sleep. Its
  processes end and its memory comes back, its row shows a moon, and opening it picks the
  conversation up. Only desks Coldfall knows how to resume; never one that is working,
  asking, on screen, half typed into, or has a shell split open. A timer or job the agent
  left running ends with it.
- **Changes shows the last turn.** Beside *Uncommitted*, **Last turn** lists only what the
  agent changed since your last prompt, new files included. For a desk that has run for
  weeks, "what did it just do" is the question. Coldfall remembers the folder when you send
  a prompt, using a throwaway copy of git's index: your index, branch and files are not
  touched.
- **Not This One Yet** (⌃⌘U): the desk on screen goes to the back of the waiting queue,
  still marked, and you go to the next. Work through the finished desks without losing
  the ones you can't answer yet.
- **Back and Forward** (⌃⌘← / ⌃⌘→) through the desks you've been on, like a browser.
- **Reopen Stopped Desk** (⇧⌘T) starts again the desk you stopped last.
- **Any agent's terminal notification counts.** A program that sends a plain terminal
  notification (OSC 9, 99 or 777) now marks its desk: Needs you when it reads like a
  question or a request, done otherwise. For agents with neither Coldfall's hook nor
  OSC 7501; where one of those speaks for the desk, it wins.

## [0.3.39] - 2026-11-13

Two desks side by side.

### Added
- **Two desks side by side.** Right-click a desk, **Open Beside**, and it appears next to
  the desk on screen: two agents, each in its own card with its own colour and state. The
  outline shows which one your keys go to; click the other to move them. Choosing the desk
  that is beside swaps the two; choosing any other desk replaces the first and keeps the
  second. Drag the gap to resize (double-click for even halves). The close button on the
  second desk's pane, or **Desks ▸ Close Beside Desk** (⌥⌘W), takes it off the screen; it
  keeps running.

### Changed
- A desk stopped on a question shows **Needs you** even while it is on screen. It used to
  read as idle there, which with two desks in view hid which one was asking.

## [0.3.38] - 2026-11-13

A colour for each desk, so you can see which agent you are in.

### Added
- **A colour for each desk.** Right-click a desk, **Colour**, and pick one of eight (or set
  `color = "teal"` or `color = "#3aa0ff"` in desks.toml). The desk's pane takes it as its
  outline, its header and a faint wash on the terminal; its tab gets a line under it and
  its row a bar. So you can see which agent you are about to type into without reading
  its name.
- More groundwork for Ghostty's terminal, still off in every release: a pane view that hosts
  it (keys, input methods, mouse, paste, copy, resize, Coldfall's theme), tried with
  `--ghostty-demo` in a build made with `COLDFALL_GHOSTTY=1`.

## [0.3.37] - 2026-11-13

Answer waiting desks from one window, and review what a desk changed.

### Added
- **Changes: read what a desk changed, and send comments back.** The Changes button over
  the terminal (or **Desks ▸ Changes…**, ⇧⌘G) lists the files changed in the desk's folder
  since the last commit, with each one's diff. Select lines, write a comment, add as many
  as you like across files, and Send gives the agent all of them in one message, each with
  its file, line and the code it is about. A send is refused, and your comments kept, while
  the desk is asking something. Coldfall only reads the repository: nothing is staged,
  committed or reverted.
- **Needs You: answer waiting desks from one window.** Click "needs you" on the status bar
  (or **Desks ▸ Needs You…**, ⌥⌘0) for every desk stopped on a question, each with its
  question, what it is about, and its choices as buttons. The choices are read off the
  desk's own screen, and a button presses its key only if that choice is still there. A
  desk whose question can't be read offers Go to Desk instead of a guess. ⌘0 still goes
  straight to the desk that has waited longest.
- **The phone inbox names the choices** ("1 Yes", "3 No…") above its plain keys, and shows
  why each desk is waiting in the list.

## [0.3.36] - 2026-11-13

Who needs you next, and why.

### Added
- **Desks by priority.** The button beside "Desks" switches the list between the selected
  group and every running desk from every group under Needs you, Done, Working and Idle,
  longest wait first. It re-sorts only while the pointer is away from the list. Also
  **Desks ▸ Desks by Priority**.
- **Next Desk and Previous Desk** (⌥⌘↓ and ⌥⌘↑) walk the list in the order shown, so by
  priority they take you to whoever needs you first.
- **Why a desk is waiting, beside its name.** "wants to use Bash", or the question it asked,
  in the desk's row and in its notification. From the agent's own words (the done hook, or a
  status report); an installed done hook is updated on launch to pass them on.
- **What a desk is doing, beside its name:** the agent's own terminal title, when it sets one.
- **Mark Unread** on a desk's right-click menu puts its green mark back until you next open it.
- **Context gauge.** A pane's header shows "ctx 62%" in orange from 60%, red from 80%.
- **Zoom Pane** (⇧⌘↩, or the button in a pane's header): one pane fills the desk; again to
  bring the others back.
- A pane's header shows the folder's **git branch** when it isn't main or master.

### Changed
- A pane's split, zoom and close buttons show while the pointer is over the pane.
- With Coldfall behind another app, the desk on screen no longer counts as being looked at:
  an answer that lands then is marked, and notified, like any other desk's.

## [0.3.35] - 2026-11-13

Fixes to the new layout, and a shorter desk list.

### Changed
- **The Desks section lists the selected group only** (plus pinned desks). Click a group and
  the list and the tabs both switch to it, so a long list of desks no longer scrolls. To
  move a desk to another group, drag it onto that group's row. Groups are renamed, sorted
  and reordered from their rows in the Groups section (right-click, or drag).

### Fixed
- **Group marks keep up.** A group's running count and mark in the desk list now change the
  moment one of its desks starts, stops or goes to work. In 0.3.34 they only caught up when
  a desk began or stopped waiting on you.
- **Many running desks no longer crowd the tab row.** Tabs that don't fit go behind a "+N"
  button (amber when one of them needs you); the desk on screen always keeps its tab.
- The Groups section follows **Keep Active Groups on Top**, as the list under it does.

### Added
- Groundwork for a faster terminal (Ghostty's), not yet switched on: `coldfall-holder` can
  be watched without being driven, and `scripts/ghostty-kit.sh` builds the library.

## [0.3.34] - 2026-11-13

A new window layout, after Herdr's: groups, tabs, and panes as cards.

### Added
- **Groups at the top of the desk list.** Each group has a coloured letter, how many of its
  desks are running, and one mark for the whole group ("1 needs you", done, working). Click a
  group to go to the desk you last used in it.
- **Tabs over the terminal.** One tab for each running desk in the current group, with its
  logo, name and state. Click to switch; the × on hover stops the desk (it asks first, as
  Stop Desk does). "+" starts another desk from the group, or a new shell desk.
- **Panes are cards.** Each pane has its own header: the desk, the agent and folder, its
  state, and split right, split down and close. With two or more panes the focused card is
  outlined.
- **Counts on the status bar.** "1 needs you · 2 working · 3 done" before the usage line.
  Click "needs you" to go to the desk that has waited longest.
- **Real logos.** Put `claude.png`, `codex.png` and so on in `~/.config/coldfall/icons/` and
  the desk list, tabs and pane headers show them. Without them, the letter badges stay.

### Changed
- **One state mark everywhere:** an amber "Needs you" pill, a blue ring while working, a green
  dot for an answer you haven't seen, a hollow circle for idle. Desk rows are one line.
- The Active / Not running split, and the needs-you banner above the list, are gone. The
  status bar and the group marks carry the same news.
- The header over the terminal is replaced by the tabs and the pane headers.

## [0.3.33] - 2026-11-13

Safer around your agents, and a desk list that shows what needs you.

### Added
- **Active and Not running.** The desk list now has an Active section at the top: every
  running desk, sorted by what it needs from you (needs you, done, working, idle). Everything
  else sits below under Not running, in its groups, and a group says how many of its desks
  are up in Active. Pinned desks keep the very top. Active re-sorts only while the pointer is
  away from the list, and at most every few seconds, so nothing moves under a click. **Desks ▸
  Show Running Desks on Top** turns it off. It replaces Move Ready Desks to Top.
- **Which agent runs each desk, at a glance:** a small badge beside its name, a letter on the
  vendor's colour (C Claude, X Codex, A Antigravity, G Copilot). A desk can have its own:
  `icon = "⛳️"` in desks.toml. The inbox shows the same badges.

### Changed
- **A compact desk list.** One line per desk (its state, name and how long ago), so a long
  list fits without scrolling; the rest (vendor, state, memory, budget, what's new) is in the
  row's tooltip, and a budget warning or news tints the time. **Desks ▸ Compact Desk List**
  goes back to two lines.
- **One set of words for a desk's state:** needs you (orange: a question for you), done
  (green: finished), working, idle. A finished desk said "answered" in the list and "done"
  everywhere else; now it's "done" throughout. The line at the top of the list tells the two
  apart: "api needs you · 3 done".
- A folded group shows orange when a desk inside needs you, green when one is done.
- The desk list takes as much of the left column as it needs, up to 70%, ahead of the file
  tree (it stopped at 45%).

### Fixed
From an audit of 0.3.32: two independent reviews of the code (Claude and Codex), then a
second Codex pass over the fixes.
- **A desk counts as having an agent only while the agent has the terminal.** A job left
  running in the background, or an agent suspended with ^Z, no longer passes for one.
- **"Needs you" clears only on an answer:** Return, Esc or a choice's number, the turn
  ending, or the agent saying it's working again. Moving through choices with the arrow keys,
  or the screen repainting, no longer clears it.
- **The inbox keeps each desk's draft to itself,** sends to the desk it was written for, and
  ignores a late screen from the desk you just left.
- **Only one holder can ever start for a desk** (a lock held for its whole life), a holder
  ending never waits on a terminal that stopped reading, a big paste waits for room instead
  of being dropped, and a desk renamed while held keeps reporting after Coldfall reopens.
- **The inbox listens only on Tailscale's own tunnel,** not any network that happens to use
  the same address range.
- **A send that times out says what it knows:** never touched (safe to retry), or taken but
  unconfirmed (check before retrying). `ask` waits for a busy desk to finish first, and
  compares against the screen as it was when its message went in.
- **`build-app.sh` stops if the build fails** and swaps the new app in only once it's whole,
  so a failed build or update leaves the installed app as it was.
- Agent mail and fan out, when they give up, stop everything the agent started, not just
  the agent.
- **A send could reach a bare shell.** After a desk's agent exited or crashed, `coldfall-cli
  send`, `ask`, the inbox, Wrap Up and commands run in a desk could type into the shell left
  behind, where text runs as a command. Each now checks the agent is really running under the
  desk first; closing the agent's own pane counts as it being gone.
- **"Needs you" could go stale.** A question asked while Coldfall was closed now shows when a
  held desk comes back; a renamed desk keeps reporting; switching to a desk (which makes it
  redraw) no longer counts as answering; and the terminal's own replies to the agent no
  longer count as you typing. Wrap Up follows the send rules too.
- **A command meant for one desk could land in another** if you switched desks in the second
  before it was typed.
- **The holder could stall** on a big paste while the agent printed a lot; both sides now
  queue instead of waiting. Two holders can no longer start for one desk, a holder only ever
  removes its own socket, a desk renamed while held stays reachable, and ending a held desk
  takes under a second and reports how it ended.
- Timers now keep running while a dialog is open, so `coldfall-cli wait`/`ask` and the inbox
  don't see Coldfall as gone. `ask` times from when its message went in. Two pastes in the
  same second no longer overwrite each other's file. Answers to `coldfall-cli read` are
  readable by your account only. Settings says so when the inbox's port is taken. Stopping
  a desk no longer reads the process table on the main thread.

## [0.3.32] - 2026-11-12

Every desk from your phone, and agents that wait for each other.

### Added
- **An inbox for your phone and other computers.** Settings, General, "Reach every desk from
  your phone or another computer" serves a small page over Tailscale: your desks grouped as
  needs you, done, working and idle; tap one for its live screen and a box to send it a
  message, or keys (1, 2, 3, arrows, Return, Esc) to answer a question it's waiting on. Every
  desk, Codex ones too, from any browser on your tailnet. Scan the QR code in Settings, or
  copy the link.

  It listens only on this Mac's Tailscale address and loopback, never the home network; it
  answers nothing without the secret in the link (kept in `~/.config/coldfall/inbox-token`,
  replaceable with New Link); it checks the Host it was reached by and refuses changes that
  don't come from the page itself; and agent output is only ever shown as text. Off by
  default.
- **Hand a desk work and wait for the answer.** `coldfall-cli wait <desk>` returns when the
  desk's turn ends or it needs you (exit 0 done, 2 needs you, 3 still working after
  `--timeout`, default ten minutes). `coldfall-cli ask <desk> "message"` sends it, waits, and
  prints just what the desk added: its reply, without the agent's input box. An agent that
  doesn't report for itself counts as done once its output has been quiet for ten seconds,
  and `wait` says that was a guess.

## [0.3.31] - 2026-11-12

Everything from the keyboard, and a look without switching.

### Added
- **Your own shortcuts.** Settings, General, Edit Shortcuts opens `keys.json`: a command's name
  (as ⌘⇧P shows it) to a shortcut like "cmd+shift+k", or "none" to take one away. Coldfall
  applies it the next time it comes to the front; a key you give a command is taken from the
  one that had it, and anything it can't use is listed in Settings in orange.
- **The meter says when you'd run out.** If, at the rate so far, a vendor's weekly quota runs
  out before it resets, the usage strip says when: "claude: at this pace you run out Fri 6 pm,
  47h before the week resets." Quiet when you're on pace, and early in the week, when one busy
  morning would skew it.
- **Peek at a desk without leaving the one you're on.** Option-click a running desk in the
  rail, or right-click it and choose Peek: its screen opens over the current desk and keeps
  up as it works. Return goes to it, Escape closes the look. Read only, so nothing you type
  lands in the wrong desk. Peeking at an answer counts as reading it; a question it's
  waiting on stays orange until you answer.
- **Run any command from the keyboard.** ⌘⇧P, or `>` in quick open, lists every menu command
  with its shortcut, and the desk on screen's own actions (stop, rename, pin, hide…) first.
  Type a few letters and press Return. Commands come from the menus themselves, so the list is
  always complete and never offers what the menus wouldn't.
- **Agents that speak OSC 7501 report to Coldfall without a hook.** The Program Status
  Protocol (also read by Herdr) lets a program say it's blocked, errored or done in one escape
  sequence. Coldfall treats blocked and error as "needs you" and done as finished, exactly as
  the done hook does, so any agent that adopts it turns orange or green on its own word.

## [0.3.30] - 2026-11-12

Know which desk needs you, and reach it from anywhere.

### Added
- **Read a desk and send it work from outside the app.** `coldfall-cli read <desk>` prints a
  desk's screen as text, scrollback included (`--lines N`). `coldfall-cli send <desk> "message"`
  types it into the desk's agent and presses Enter, as if typed there. A send waits while
  someone is partway through typing into that desk (up to a minute after their last key), and
  is refused on a desk stopped on a question, so it can never answer a permission prompt, or
  on a plain shell, where it would run as a command. With these, an agent driven from a phone
  can check on any desk and hand it work, Codex desks included.
- **"Needs you" is its own state.** A desk whose agent stopped on a question (a permission, a
  choice) shows orange with ◉ and "needs you", sits first in the needs-you line, and stays that
  way until you answer it, not just look. A finished desk is still green. Needs the done hook.
- **Notifications.** When a desk you aren't looking at needs you or finishes, a notification
  if Coldfall is in the background (click it to go there), a sound if it's in front. Only on
  the agent's own word, never on a guess from output, and nothing from the conversation is
  shown. Settings, Agents, "Tell me when a desk needs me or finishes".

### Changed
- A working desk shows a still blue dot instead of a spinner. A rail of spinners pulled the
  eye away from the one desk that needed you, and redrew the rail several times a second.

## [0.3.29] - 2026-11-12

Desks that outlive a quit.

### Added
- **Desks can keep running when Coldfall quits.** Turn on "Keep desks running when Coldfall
  quits" in Settings, Desks, or set `keep_running = true` on one desk in desks.toml. A held
  desk's agent carries on while Coldfall is closed, updating or crashed, and Coldfall picks it
  back up when it opens, with its screen as it was. A small `coldfall-holder` process keeps
  each one; what it keeps for the screen stays in memory and is never written to disk. Off
  by default. `coldfall-cli holders` lists them, and `coldfall-cli holders end <desk>` ends one.
- **Quitting asks about held desks.** Keep them running (the default) or end them, with what
  they cost in memory, about 400 to 600 MB per agent. An update relaunch keeps them without asking.
- **After a restart of the Mac, Coldfall offers the desks back.** The launch screen names the
  desks that were running when Coldfall last closed and starts them all with one button, each
  picking up its conversation.

### Changed
- Settings headings keep "Coldfall" and "Project Coldfall" capitalized.

## [0.3.28] - 2026-11-09

The done hook stays put.

### Fixed
- Running the test suite deleted the real done hook (`~/.config/coldfall/done-hook.sh`), so agents
  stopped reporting when they finished and every Claude turn ended with "Stop hook error … exit 127".
  Uninstalling now deletes only the hook in the folder it was given, and the tests never touch the real
  config or data folders. If you ran the tests since 0.3.24, turn the done hook on again in Settings, Agents.

## [0.3.27] - 2026-11-08

Start a desk from your phone.

### Added
- Open a desk from your phone. An agent you are driving remotely (Claude's
  Remote Control, or SSH) can run `coldfall-cli open <desk>`, and the desk
  starts in Coldfall the way a click starts it: in the list, with its own
  settings, picking up its last conversation. It starts in the background
  unless you add `--show`, and it answers with one line saying whether it
  worked. `coldfall-cli running` lists which desks are going and which have an
  answer waiting. Only desks already in your list can be opened, and hidden
  ones stay closed.

## [0.3.26] - 2026-10-30

A first launch that fits the Mac and speaks plainly.

### Changed
- New setups follow the Mac's light or dark setting. Existing setups keep what
  they have; Settings, Appearance changes it.
- The Welcome window is written for people who don't live in a terminal.

## [0.3.25] - 2026-10-30

A calmer look, and timers that stop crying wolf.

### Changed
- A calmer desk list: labels as you typed them rather than in capitals, larger
  desk names, more room between rows, softer corners, and warmer neutral colors
  for the default theme's chrome. The terminal's colors are unchanged.
- The same calm everywhere else: Settings, Welcome and Usage headings in larger
  sentence case instead of tiny capitals, soft dividers between panes in place
  of a hard line, and easier type in the terminal header and the reader's title.

### Fixed
- A desk with a timer in its conversation turned green every time the timer
  ran, all day, with nothing to say to you. With agents reporting when they're
  done, a finished turn now turns a desk green only if you sent that desk
  something since you last read it. An agent asking for you always does.

## [0.3.24] - 2026-10-16

Green on the agent's word, not a guess.

### Added
- **Agents can say when they're done.** Settings, **Let agents say when
  they're done**, adds a small hook to Claude Code (and Codex, if it's set
  up) that notes when a desk's agent finishes or asks you something. A desk
  that reports turns green on the agent's word instead of a guess from its
  output, so repaints, notices and status lines can't fake it. Claude Code's
  one-minute "waiting for your input" reminder doesn't count. The hook writes
  one line to a file on this Mac and sends nothing. Click again to remove it,
  and Remove Files takes it out too. Codex asks you to trust a new hook once:
  run /hooks in a Codex desk. `coldfall-cli hooks install` does the same.

## [0.3.23] - 2026-10-16

Green only for lines that are actually new.

### Fixed
- Desks you had read could still turn green after sitting idle for a while.
  A notice appearing under the input box (Claude Code's "update installed",
  for one) pushed every row up by one, and a row-by-row comparison read that
  as a whole new screen. A desk now turns green only when a line appears that
  wasn't on its screen before, anywhere, with numbers ignored, so moved text
  and ticking timers don't count.

## [0.3.22] - 2026-10-09

Green means something new, and "new" says where to look.

### Fixed
- A desk you had read could turn green again later with nothing new on it.
  Reading a long answer means scrolling up, and the screen Coldfall noted when
  you left was that page of history, so the next quiet repaint at the bottom
  looked like news. It now compares the live screen, wherever you scrolled.
- The "2 new" on a desk was orange, the colour of Stop Desk in the menu, and
  nothing said what to click. It's blue now, hovering it says what it means,
  and the right-click menu opens with **See What's New on This Desk**, which
  shows what was added and clears it.

## [0.3.21] - 2026-10-01

The desk in front of you says what it is doing.

### Fixed
- The desk you were looking at always said "idle", even while its agent was
  answering in front of you. It now says "working" while output arrives and
  "idle" once it stops. Typing doesn't count: the echo of your own keystrokes
  isn't the agent working. It still never turns green, since you can see it.

## [0.3.20] - 2026-10-01

Finished desks come to you, and the ones you live in stay on top.

### Added
- **Ready desks move to the top.** A desk that is waiting on you already
  turned green and was named in the "needs you" line; now its row rises to
  the top of the rail too, right under that line, and goes back to its place
  once you've looked at it. Rows only move while the pointer is away from the
  rail, so nothing shifts under a click. Right-click the rail, or use the
  View menu, to turn **Move Ready Desks to Top** off.
- **Pin a desk to the top.** Right-click a desk, **Pin to Top**. Pinned desks
  sit above everything else in the rail, in your order, whatever group they
  belong to, and cmd-1..9 count from them. Saved in desks.toml as
  `pinned = true`.

## [0.3.19] - 2026-09-30

A helper for writing a clearer prompt, built by the codex desk.

### Added
- Write a prompt: a local helper in the terminal header and Edit menu. Describe
  the outcome, context, boundaries, and what a good result looks like; build an
  editable draft and copy it into any agent. No model calls, automatic sending,
  or reading desk content. Drafts stay in memory while the app is open.

## [0.3.18] - 2026-09-25

A review of the whole app by Fable 5.1, and what it found. Subagents are
counted in the week's usage, the reopen question quotes dollars, several
crash shapes are gone, the update server turns away floods, and the app
builds from source on the macOS 27 Command Line Tools.

### Changed (building from source)
- The terminal library, SwiftTerm, now comes from a fork pinned to one
  commit: version 1.20.0 plus one line that stops its Metal shader being
  compiled as a package resource. Swift 6.4's package manager (the macOS 27
  Command Line Tools) hands that shader to the Metal compiler, which the
  Command Line Tools don't include, so a source build failed with "unable
  to spawn process metal". Nothing in the app changes: the Metal renderer
  is never turned on, and the library loads the shader at run time anyway.

### Changed (update server)
- The update-check server turns away more than 20 requests a minute from
  one address (a real install checks once a day), keeps its daily estimates
  for 45 days instead of forever, accepts only version strings shaped like a
  release tag, and caps the stats page's per-version breakdown so a flood
  of made-up versions can't run up the bill or lock the page. The stats key
  may be sent in a header instead of the address.
- The CI guard that keeps the app from spending tokens on its own now
  catches any call of a runtime's argv or a `-p` literal, not one spelling.

### Fixed (stability)
- The file watcher that opens what an agent just wrote touched one set of
  paths from two threads at once, the same shape as the earlier usage-scan
  crash. It now does all of that on one queue.
- Remove, Rename, Hide and MCP Servers acted on a desk's position in the
  list as it was before their dialog opened; if desks.toml was reloaded
  while the dialog was up, they could act on the wrong desk or crash. They
  find the desk again by name afterwards.
- Editing desks.toml in an editor that autosaves could kill a running agent
  the moment a half-typed `[desk.]` header was saved. A desk missing from
  the file now gets five seconds to come back before its session is ended.
- The Start screen tracked its desk by position, so after a reorder Return
  could start a different desk than the one named. It tracks by name.
- Stop Desk read the whole conversation history on the main thread before
  its dialog appeared, a visible freeze on a long-lived folder. Off-main now.
- A desk removed while its "pick up or start clean" question was being
  prepared could start an orphan process nobody tracked. It no longer starts.
- If the agent pane exited and a shell pane remained, Wrap Up and "run this
  in the desk" would type into the shell. Both now say the agent has exited.
- Switching desks re-read every transcript to redraw one line of the meter
  strip; it redraws from the last reading instead.
- Hiding the desk on screen leaves you on a desk that is still in the list.

### Fixed (usage numbers and advice)
- **Subagents were not counted.** Claude Code keeps a subagent's transcript
  under its session's folder, and the scans stopped at the top level, so
  every token a subagent spent was missing from the week (241 such files on
  one Mac). They are counted now, under the desk that ran them.
- **"Coming back after a break" over-counted.** It flagged any big cache
  write, so a new conversation's first turn, a compaction and a big file
  read mid-flow all counted as rebuilds after a break. A rebuild is now a
  big write an hour or more after the previous turn of the same
  conversation, which is when Claude Code's cache has actually lapsed.
- **"Twice the usual price" was wrong by a factor of ten or more.** A
  rebuild is twice the *fresh* price, but a warm turn is a cache read at a
  twentieth of it, so picking up a big conversation after a break costs 20
  to 40 times a warm turn. The reopen question now says the dollars for
  that conversation ("about $4.80; once warm, about $0.12"), and the usage
  window's heading says the same.
- The cache note counted context written to cache as cached, and could
  call a write-heavy week "the cheap way to work". Writes count as
  uncached now, which they are.
- "LAST 14 DAYS" only ever held this week; it says "EACH DAY THIS WEEK".
- The usage window rescans when the week has rolled over or its numbers
  are older than two minutes, instead of showing last week under a new
  date. Budgets shown there are re-read each time.
- MCP server counts in the advice are matched by the title a desk's
  conversation carries, so a desk whose conversation is named differently
  is no longer missed.
- The Sonnet comparison is labelled an estimate wherever it appears.
- Copilot's premium-request month starts at midnight UTC, as GitHub's does.
- A budget's spent figure rounds down, so "$50 of $50" only appears when
  it really is over. Percentages round the same way everywhere, and the
  CLI omits a dollar figure for vendors Coldfall doesn't price rather than
  printing 0.

### Security
- The Claude limits recorder wrote a per-desk file named after whatever
  Claude reported as the session name, unsanitised, so a name containing
  `../` could overwrite a file outside its folder. Names are now reduced to
  plain characters and can never be a path.
- The recorder embedded your own statusline command in double quotes with
  no escaping, so a command containing `"$@"`, `$` or backticks broke the
  whole script. It is now single-quoted, and read back the same way.
- A saved release link is checked again before it is opened, so an edited
  update.json can't send the browser anywhere but this project's GitHub.
- A Codex profile name and an SSH host alias offered as desks were put into
  the desk's command unquoted; both are quoted now, as everything else is.
- `Shell.quote` now quotes a word starting with `=`, which zsh expands.

### Fixed
- A budget that was an absurd or non-finite number (`1e300`, `inf`) crashed
  the app on every save. Budgets are now checked on the way in and written
  safely, and Settings refuses the same values.
- Turning on live limits a second time silently dropped your own statusline;
  now it keeps wrapping the one the first install wrapped.
- Resume matched a desk's title anywhere in a transcript's text, so a
  session that merely quoted such a record could be resumed as that desk.
  It now matches the record itself.
- The reopen question could silently never appear for a big transcript
  whose tail happened to be cut inside a multi-byte character, and for one
  whose last turn sat behind a huge tool result. Both are read correctly.
- A desk renamed by editing desks.toml now keeps its conversation, as a
  rename made in the app already did, and a desk whose conversation goes by
  another title (`conversation`) resumes, starts and is measured by it.
- desks.toml: an array split across lines was read as empty and then
  written away; `\u00e9` escapes read as letters; a CRLF file mangled every
  name; a desk's `agent` was dropped on save when it also had a command; a
  `[desk."a.b"]` table this version can't read was deleted on save. All
  fixed, all round-tripped in tests.
- A model id the price table hasn't met is priced by its family (a new
  Haiku as Haiku), not as Opus.
- The login-shell PATH lookup is locked; a background read during the one
  write at launch was a data race.

### Fixed
- **Programs run in a desk can use the microphone and camera.** The app
  didn't declare either, so macOS killed any program in a desk the moment
  it opened the mic (exit 134), before asking permission: a meeting
  recorder worked in Terminal and died in a desk. The first time now,
  macOS asks, once, for Project Coldfall.

## [0.3.17] - 2026-09-24

A weekly budget per desk.

### Added
- **A weekly budget per desk.** `budget = 50` in desks.toml, or the budget
  field in Settings, gives a Claude desk a dollar budget for the week. Its
  row turns orange at 80% and red when it's over ("$62/$50"), the usage
  window's This week tab shows each desk against its budget, and the Start
  screen says so before an over-budget desk starts. Nothing is stopped or
  paused: it's there so you notice. Claude only, since Coldfall prices only
  Claude.

## [0.3.16] - 2026-09-23

A Start button for any desk that isn't running.

### Changed
- **Picking a desk that isn't running shows its Start button first**, the
  same screen as at launch, so a stray click starts nothing. Return starts
  it. Running desks still switch at once, and a desk you stop goes straight
  back to its Start screen. Settings ▸ Desks turns it off for one-click
  starts.

## [0.3.15] - 2026-09-23

Deleting takes a deliberate click, and Remove Files moves away from Quit.

### Changed
- **Remove Project Coldfall's Files moved to Settings ▸ General.** It sat
  just above Quit in the app menu, one slip away. Its dialog, and Remove
  Desk's when there's no name to type, now take Return as Cancel: deleting
  needs a deliberate click. The Updates tab is now General.

## [0.3.14] - 2026-09-23

Opening the app starts nothing, and shells get desks of their own.

### Changed
- **Opening the app starts nothing.** It opens on the desk you were last
  on, shown but not started, with a Start button (or Return). Before, it
  started the default desk every launch, using its memory and, for a big
  conversation, asking about it before you'd done anything.

### Added
- **Desks ▸ New Shell Desk** (⌘N): a plain shell as its own desk, named
  shell-2, shell-3 and so on, in the folder of the desk you're on.

### Fixed
- The agent update notice never appeared: reading a CLI's version could
  wait forever when that CLI left something running in the background, so
  the check never finished. Output now goes to a file, which a lingering
  process can't hold open.

## [0.3.13] - 2026-09-23

Where your tokens go, and what to change; picking up where you left off, or starting clean.

### Fixed
- **Claude prices were out of date.** Opus 5.5 (released 2026-09-22) wasn't
  priced at all, cache reads were assumed to cost a tenth of input on every
  model (Opus 5.5 is a twentieth, Fable 5.1 a fortieth), and cache writes
  were priced as the five-minute cache when Claude Code writes the one-hour
  one at twice the input price. Dollar figures now come from one dated table
  and from the cache split Claude Code records, and the text that said the
  cache lasts "a few minutes" says an hour.

### Added
- **What's filling the conversations**, in Where it went: how much tool
  output each desk took in this week (command output, file reads, browser
  automation, images), how many jobs it handed to a subagent, and advice
  when one stands out. A subagent does the messy reading in its own
  conversation and hands back only the answer, which is the habit that
  keeps a big desk small. Screenshots get their own note: each is sent
  again on every later turn.
- **When an agent updates, the rail says so**: "Claude Code updated to
  2.1.280", with What's New opening the vendor's own release notes. Checked
  once a launch by asking each CLI its version, locally, with no tokens.
- **Pick up where you left off, or start clean.** A desk still picks up its
  conversation when you open it; that's the default and nothing about it
  changed. When a big one (150K tokens or more) has sat for an hour, opening
  the desk offers a clean start too, because the first message would
  re-send all of it at a little over the usual price. A clean start keeps
  the desk's name, folder, instructions and memory files, and nothing is
  deleted: `/resume` in the desk reopens the old conversation.
- **Wrap Up & Stop.** Stopping a desk with a big conversation says first
  that it will pick up where you left off, then offers Wrap Up for when
  you're done with a topic: the desk saves what's worth keeping to its own
  notes, you check it, and next time a clean start is the suggestion.
- The question can be switched off for every desk (Settings, Desks) or one
  desk (right-click it, Ask Before Reopening a Big Conversation, or "Don't
  ask" in the dialog itself).
- Where it went counts **cache rebuilds**: each time a big conversation
  was picked up after its cache lapsed, and what that cost.
- Two desk settings for desks that run their own script: `fresh`, the
  command that starts it with a new conversation (`desk money new`), and
  `conversation`, the title its conversation carries when it isn't the
  desk's name.
- The usage window has three tabs: **Plans** (what's left of each), **This
  week** (where it went, by vendor, desk and day) and **Where it went** (why:
  cache reuse, model mix, the smallest turn each desk sent, and what to
  change). It was one long column, and the answer you wanted was three
  scrolls away. The scan runs once; switching tabs re-reads nothing.
- **Where it went**, a tab in the usage window (⇧⌘U). How much of your
  input was read from cache rather than sent fresh, the model mix with what
  the same tokens would have cost on a smaller model, the smallest turn each
  desk sent all week, and a short list of what to change, written from your
  own numbers. Anything projected rather than measured says so.
- `coldfall-cli tokenomics [--days N]` prints the same reading as JSON, and
  `--usage` snapshots the usage window.

## [0.3.12] - 2026-09-22

Stop Desk and Remove Desk no longer look alike.

### Changed
- A desk's right-click menu tells Stop and Remove apart. Stop Desk has an
  orange stop icon, Remove Desk a red trash icon and red text, each with a
  line saying what it does, and Remove sits alone at the bottom behind its
  own separator. Two plain lines of text, one above the other, made the
  destructive one the easy one to hit.

## [0.3.11] - 2026-09-22

One look at what's new answers for every desk.

### Fixed
- Seeing what's new on one desk now answers for every desk of that runtime.
  Your own skills, hooks and plugins apply to all of them, so one plugin
  update lit up "1 new" on every Claude desk and had to be dismissed desk
  by desk. Anything from a desk's own folder is still that desk's own.

## [0.3.10] - 2026-09-22

A new app icon.

### Changed
- A new app icon: the two pipes from the `coldfa||` wordmark, in the same
  green as the app, offset so they read as pipes rather than as a pause
  button. The old one was a dark grey square that disappeared into a dark
  Dock and said nothing about the app.

## [0.3.9] - 2026-09-22

A crash fix, and a way out.

### Added
- **Project Coldfall ▸ Remove Project Coldfall's Files…** It lists the two
  folders Coldfall owns and what's in them, with sizes, puts `statusLine`
  in each Claude account's settings.json back the way it was, and deletes
  the folders. It says up front that your agents aren't touched, because
  they aren't: Coldfall launches the vendors' CLIs and nothing it does is
  load-bearing for them.

### Fixed
- The app could crash while the usage meter refreshed. The strip at the
  bottom and the usage panel each scan on their own thread, and two scans
  running at once wrote to the same list. Each scan now keeps its own, and
  the usage cache is locked.

## [0.3.8] - 2026-09-22

More than one Claude plan, a guide, and green checks that mean something.

### Added
- **More than one Claude plan.** `account = "~/.claude-second"` on a desk,
  or the account field in Settings, runs that desk's Claude on a second
  login (Claude Code's `CLAUDE_CONFIG_DIR`). The rail and the meter name it
  `claude-second`, with its own usage and, once its recorder is on, its own
  weekly limit, so you can see which plan has room. It resumes from that
  account's conversations, What This Desk Has reads that account's
  settings, and agent mail and fan out can send a question to it.
- A guide at https://project-coldfall.vercel.app/guide: what the app is
  for, your first ten minutes, setting up desks, a normal day, agent mail,
  usage, and every shortcut.

### Fixed
- A desk you had just read no longer turns green again on its own. Agents
  repaint their screen when you leave them, and when their status line
  ticks, and that output counted as news. Now a desk only shows as needing
  you if what it shows, above its input box and status line, has changed
  since you left it.

## [0.3.7] - 2026-09-21

Antigravity replaces Gemini CLI, and the needs-you line can be cleared.

### Added
- **Antigravity** as a runtime (`runtime = "antigravity"`, the `agy`
  command). Google moved Google AI Pro and Ultra subscribers from Gemini CLI
  to the Antigravity CLI in June 2026, so on those plans this is the Google
  desk to use. Welcome and Settings show how to install it, the rail offers
  a desk once it's installed, and What This Desk Has lists its MCP servers
  and skills.
- The "needs you" line at the top of the rail has an ×, and Clear on its
  right-click menu, to mark every waiting desk as seen without opening them.

### Removed
- Gemini CLI. Google no longer lets personal accounts sign in to it, so
  Coldfall stops offering, installing or making desks for it. Antigravity
  takes its place.

### Fixed
- A desk removed from desks.toml kept its terminal running out of sight,
  and could keep a "needs you" line up for a desk that no longer existed.
  Its processes now end with it.
- Removing an agent's last desk no longer brings back the offer to add one.

## [0.3.6] - 2026-09-21

New agents get offered a desk, and Copilot shows up in the meter.

### Added
- Copilot usage in the meter: tokens this week, read from the records Copilot
  CLI keeps on your Mac, and premium requests this month, which is what a
  Copilot plan counts. Click the meter for the breakdown. Your plan's
  allowance lives on github.com, so there's no percentage for Copilot yet.
- An agent installed after the first run gets offered a desk. When Coldfall
  finds Copilot, Gemini or another supported CLI with no desk (at launch,
  when you switch back to the app, and every minute), the top of the rail
  says "Copilot is installed. Give it a desk?" with Add desk and Not now.
- Coldfall finds CLIs wherever your login shell would, including ones
  installed with npm under nvm, not just in a few fixed folders.

## [0.3.5] - 2026-09-21

Security fixes, live desks.toml, and a rail that can keep busy groups on top.

### Added
- **Keep Active Groups on Top**, from the rail's right-click menu or the
  Desks menu, off by default. Groups with a desk that needs you rise first,
  then the most recently used; idle ones sink. It only reorders when the
  pointer isn't over the rail, at most every 30 seconds, so nothing moves
  under a click. Your own order is kept underneath: cmd-1 to cmd-9 stay on
  it, and turning this off puts the rail back.
- Coldfall picks up changes to desks.toml while it runs, from an agent, a
  script or an editor. A desk renamed on disk keeps its running terminal
  under the new name.
- A landing page, at https://project-coldfall.vercel.app. Its source is
  `server/public/`; the pictures are of made-up desks.

### Security
- Values read from desks.toml (a desk's name, agent, model, runtime and
  folder) are quoted before they reach the shell. A desk or folder name
  containing `;`, `$( )` or a quote could otherwise have run as a command.
- Saving from the app no longer overwrites an edit someone else made to
  desks.toml. If the file changed first, the app loads that version and asks
  you to redo your change; Settings won't save over a file edited while it
  was open.
- Stop Desk's final kill checks each process is still the one it saw, by its
  start time, so a process that reused an ended one's number is never hit.
- The update check only opens release links on this project's GitHub page.

### Fixed
- Tree on Top (cmd-T) moves the desks and the file tree on screen again. It
  changed the setting but left both where they were until a relaunch.
- Starting a desk no longer reads session files on the main thread, so the
  app can't stall on a Mac with a long history. Config files too big to be
  real are skipped instead of read.
- A desk's memory figure no longer lingers after it stops or restarts.
- Agent mail's read-only and scope notes always name the vendor you picked.

## [0.3.4] - 2026-09-21

Hide a desk without losing it.

### Added
- **Hide Desk** on a desk's right-click menu takes it out of the rail and
  cmd-1 to cmd-9 but keeps it, with its settings and conversation, as
  `hidden = true` in desks.toml. A running desk is offered a stop too. The
  bottom of the rail says how many are hidden; click to list them, and
  right-click one to unhide it. Quick open (cmd-P) still finds them.

## [0.3.3] - 2026-09-21

A bug fix: desks stop asking for you after you've already looked.

### Fixed
- A desk no longer turns green again right after you've looked at it and
  moved on. Leaving a desk takes its keyboard focus, the terminal tells the
  agent, and the agent redraws; that redraw counted as new output. Output in
  the moment after leaving is now ignored, and a real answer still shows.

## [0.3.2] - 2026-09-21

See what each desk has, and know when it changes.

### Added
- A first run with no agent CLI installed is no longer a dead end. The
  welcome screen shows how to install Claude Code, Codex, Gemini CLI, Copilot
  CLI and Ollama, with what each needs, a copy button and its docs, and
  **Check again** finds a new install without a relaunch. Settings ▸ Agents
  shows the same line next to any vendor that isn't installed.
- **What This Desk Has…** on a desk's right-click menu lists its MCP servers
  (and which run on this Mac), hooks (commands that run by themselves),
  skills and plugins, read from Claude, Codex or Gemini's own files.
- **MCP Servers…** works for Codex desks too, switching off servers from
  `~/.codex/config.toml` for that desk alone.
- **What changed.** What This Desk Has now marks what's new, updated or gone
  since you last looked, and names each change at the top. When a desk starts
  with something new (a plugin that added a hook, say), its row in the rail
  says "2 new" until you look. The first look is a baseline, not a list of
  everything. `coldfall-cli inventory <desk>` prints the same as JSON.

### Fixed
- The README's install commands work when pasted: the app's path has a
  space and wasn't quoted. It also says how to get past the macOS warning on
  macOS 15 and later, where right-click ▸ Open no longer does.
- Renaming a desk Coldfall starts itself no longer loses its conversation. It
  remembers the conversation's id (as `session` in desks.toml) and reopens it
  under the new name.

## [0.3.1] - 2026-09-21

Trim what each desk runs, and a cleaner Settings.

### Added
- A daily update check. The title strip shows a link when a newer release is
  out. The check sends a random ID made on your Mac, the app version and the
  macOS version, which is also how installs are counted; nothing else, and
  the server keeps no list of IDs. On by default; a new install sees it on
  the Welcome screen, and it can be turned off in Settings. See "What
  Coldfall sends" in the README.

- **MCP Servers…** on a desk's right-click menu switches off MCP servers from
  its folder's `.mcp.json` for that desk alone, so a desk that never reads
  mail doesn't start a mail server. claude.ai connectors and plugins are left
  alone. Saved as `mcp_off` in desks.toml. Claude desks for now.

### Changed
- Settings is split into Desks, Appearance, Agents and Updates tabs, sized to
  fit the screen. It used to be one column taller than a laptop display.

### Fixed
- Editing a desk in Settings no longer drops what the form doesn't show: its
  agent, model and whether it's the default.
- Double-clicking the title strip a second time now puts the window back.
- Release downloads no longer contain the path of the folder they were built
  in. The zips for 0.1.0, 0.2.0 and 0.3.0 have been replaced with cleaned
  copies of the same builds. New releases are made with
  `scripts/release-zip.sh`, which checks for this before it finishes.

## [0.3.0] - 2026-09-21

Desks pick up where they left off, and the rail shows which ones are waiting
on you.

### Added
- Rename a desk: right-click it, **Rename Desk…**. A running desk keeps running
  under the new name.
- Drag desks in the rail to reorder them. Dropping a desk among another group's
  desks, or on a group's header, moves it into that group. cmd-1 to cmd-9
  follow the new order.
- **Needs you**: when desks are waiting on you, a line at the top of the rail
  names them, oldest wait first. Click it, or press cmd-0, to go to the one
  that has waited longest. A folded group shows how many of its desks are
  waiting, so folding one no longer hides them.
- Desks Coldfall starts itself now pick up where they left off. A Claude desk
  reopens its own conversation (the newest one carrying the desk's name), and
  a Codex desk reopens its latest conversation in the desk's folder. Desks
  with their own command still run exactly that command.
- Drag a group's header to move the whole group, desks and all.
- **Sort Desks A to Z**: right-click a group header or empty space in the rail,
  or use the Desks menu. Groups sort by name, and so do the desks in each
  group. Ungrouped desks stay on top. It sorts once, so you can still drag
  afterwards.
- **Stop Desk…** on right-click ends a desk's processes and frees their memory.
  Click the desk to start it again.
- Each running desk shows its memory in the rail, measured across its whole
  process tree (the agent and every MCP server it started).
- Quick open (cmd-P): one box that finds a desk or a file.
- Layout toggles in the title strip for the rail, the reader and the usage
  meter (cmd-B, opt-cmd-B, cmd-J).
- A header over the terminal with split and close buttons.
- The reader sits in the window as a pane by default, and can be popped out.
- Markdown renders in the reader instead of showing its source.
- A real title strip: nothing sits under the window buttons, and
  double-clicking it fills the screen without hiding the dock.
- VS Code style explorer (EXPLORER title, the folder's name, file icons) and
  Cursor style desk rows (status, name, time since last output).

### Fixed
- Hiding the reader no longer leaves a dark line down the terminal where its
  edge used to be.
- A stopped desk no longer leaves a `<defunct>` process behind until the app
  quits.
- **Stop Desk…** now ends the agent too. It used to end only the shell, which
  ignores that signal, so the agent kept running unseen, still holding its
  memory, and starting the desk again opened the same conversation a second
  time. Closing a split pane had the same problem.
- The stop and update dialogs said every desk starts fresh. They now say what
  actually comes back.
- cmd-1 to cmd-9 now match the rail even when a group's desks are scattered
  through `desks.toml`.
- Saving `desks.toml` no longer stacks another copy of the header comment at
  the top each time.
- The rail no longer repaints every row three times a second while nothing
  changes.
- Saving desks.toml dropped a desk's `model`, so any edit from the rail would
  have reset an ollama or grok desk to its default model.
- macOS stops asking for Documents access after every rebuild, when the local
  signing certificate is installed (`scripts/make-signing-cert.sh`).
- Every window follows the theme, not just the main two.

## [0.2.0] - 2026-09-20

Renamed from Deskwork to **Project Coldfall**. Existing config and history move
over on first launch, with a link left at the old paths.

### Added
- Fan-out: one question across many directories, priced before it runs, with a
  progress view and a cancel that stops the work.
- VS Code Dark Modern and Light Modern themes, dark by default.
- The rail shows when a desk has answered while you were looking elsewhere,
  and the dock badge counts them.
- Drag a file onto a desk, or paste a screenshot into one.
- An Edit menu, so copy and paste work everywhere.
- A contributor licence agreement (CLA.md).

### Fixed
- A fan-out slice could deadlock on a full pipe and sit forever.
- Codex vanished from the usage meter when its newest log had no limits in it.
- Scanning usage took 12 seconds; it is now cached.
- Theme settings in desks.toml were ignored, and saving desks wiped them.
- CI had been red for four commits unnoticed; the privacy guard now passes.

## [0.1.0] - 2026-09-20

First build.

### Added
- Desks: persistent agents in named terminals, started on first click, grouped
  and collapsible, configured in `~/.config/coldfall/desks.toml`.
- Runtimes for Claude, Codex, Gemini, Copilot, Grok, Ollama and plain shells.
- SSH hosts from `~/.ssh/config` offered as desks.
- A folder tree and a reader with tabs and syntax highlighting; files an agent
  writes open themselves.
- A cross-vendor usage meter with live plan limits.
- A mailbox bridge for handing work between vendors.
- Splits: up to four terminals per desk.
- Update from inside the app.
- Tests, CI, and guards that keep the core free of UI code and keep private
  paths out of the repo.

[Unreleased]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.96...HEAD
[0.3.96]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.95...v0.3.96
[0.3.95]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.94...v0.3.95
[0.3.94]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.93...v0.3.94
[0.3.93]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.92...v0.3.93
[0.3.92]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.91...v0.3.92
[0.3.91]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.90...v0.3.91
[0.3.90]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.89...v0.3.90
[0.3.89]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.88...v0.3.89
[0.3.88]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.87...v0.3.88
[0.3.87]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.86...v0.3.87
[0.3.86]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.85...v0.3.86
[0.3.85]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.84...v0.3.85
[0.3.84]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.83...v0.3.84
[0.3.83]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.82...v0.3.83
[0.3.82]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.81...v0.3.82
[0.3.81]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.80...v0.3.81
[0.3.80]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.79...v0.3.80
[0.3.79]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.78...v0.3.79
[0.3.78]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.77...v0.3.78
[0.3.77]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.76...v0.3.77
[0.3.76]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.75...v0.3.76
[0.3.75]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.74...v0.3.75
[0.3.74]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.73...v0.3.74
[0.3.73]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.72...v0.3.73
[0.3.72]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.71...v0.3.72
[0.3.71]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.70...v0.3.71
[0.3.70]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.69...v0.3.70
[0.3.69]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.68...v0.3.69
[0.3.68]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.67...v0.3.68
[0.3.67]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.66...v0.3.67
[0.3.66]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.65...v0.3.66
[0.3.65]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.64...v0.3.65
[0.3.64]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.63...v0.3.64
[0.3.63]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.62...v0.3.63
[0.3.62]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.61...v0.3.62
[0.3.61]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.60...v0.3.61
[0.3.60]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.59...v0.3.60
[0.3.59]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.58...v0.3.59
[0.3.58]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.57...v0.3.58
[0.3.57]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.56...v0.3.57
[0.3.56]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.55...v0.3.56
[0.3.55]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.54...v0.3.55
[0.3.54]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.53...v0.3.54
[0.3.53]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.52...v0.3.53
[0.3.52]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.51...v0.3.52
[0.3.51]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.50...v0.3.51
[0.3.50]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.49...v0.3.50
[0.3.49]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.48...v0.3.49
[0.3.48]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.47...v0.3.48
[0.3.47]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.46...v0.3.47
[0.3.46]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.45...v0.3.46
[0.3.45]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.44...v0.3.45
[0.3.44]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.43...v0.3.44
[0.3.43]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.42...v0.3.43
[0.3.42]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.41...v0.3.42
[0.3.41]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.40...v0.3.41
[0.3.40]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.39...v0.3.40
[0.3.39]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.38...v0.3.39
[0.3.38]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.37...v0.3.38
[0.3.37]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.36...v0.3.37
[0.3.36]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.35...v0.3.36
[0.3.35]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.34...v0.3.35
[0.3.34]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.33...v0.3.34
[0.3.33]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.32...v0.3.33
[0.3.32]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.31...v0.3.32
[0.3.31]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.30...v0.3.31
[0.3.30]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.29...v0.3.30
[0.3.29]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.28...v0.3.29
[0.3.28]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.27...v0.3.28
[0.3.27]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.26...v0.3.27
[0.3.26]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.25...v0.3.26
[0.3.25]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.24...v0.3.25
[0.3.24]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.23...v0.3.24
[0.3.23]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.22...v0.3.23
[0.3.22]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.21...v0.3.22
[0.3.21]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.20...v0.3.21
[0.3.20]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.19...v0.3.20
[0.3.19]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.18...v0.3.19
[0.3.18]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.17...v0.3.18
[0.3.17]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.16...v0.3.17
[0.3.16]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.15...v0.3.16
[0.3.15]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.14...v0.3.15
[0.3.14]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.13...v0.3.14
[0.3.13]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.12...v0.3.13
[0.3.12]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.11...v0.3.12
[0.3.11]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.10...v0.3.11
[0.3.10]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.9...v0.3.10
[0.3.9]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.8...v0.3.9
[0.3.8]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.7...v0.3.8
[0.3.7]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.6...v0.3.7
[0.3.6]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.5...v0.3.6
[0.3.5]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.4...v0.3.5
[0.3.4]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.3...v0.3.4
[0.3.3]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/anthonyproctor/project-coldfall/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/anthonyproctor/project-coldfall/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/anthonyproctor/project-coldfall/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/anthonyproctor/project-coldfall/releases/tag/v0.1.0
