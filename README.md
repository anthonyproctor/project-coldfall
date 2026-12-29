<h1 align="center"><code>coldfa||</code></h1>

<p align="center"><b>Project Coldfall</b></p>

**Every AI you pay for, working together, with one meter that shows what each one has left before you run out.**

Project Coldfall is a macOS terminal for running several long-lived AI agents side by side: Claude Code, Codex, Antigravity, Copilot, or a local model through Ollama. A strip along the bottom reads each vendor's real remaining quota and shows it in one place, so you find out on Tuesday that Claude is nearly spent for the week and Codex still has room, not on Thursday when a session dies mid-task. Each agent lives on a persistent desk that keeps its own folder, its own memory and its own conversation, so you switch between them instead of starting over.

<p align="center"><img src="server/public/img/app.png" width="820" alt="Project Coldfall with a demo project open: groups and desks on the left, each desk with a mark for what it needs and one reading wants to use Bash; tabs and a test run in the terminal; a plan file in the reader"></p>

<p align="center"><img src="server/public/img/meter.png" width="820" alt="The cost meter: claude 72 percent of the week used, codex only 12 percent, with the hint to send the next task to codex"></p>

macOS 13 or later · Swift · MIT licensed · early, but it runs

[![build and test](https://github.com/anthonyproctor/project-coldfall/actions/workflows/ci.yml/badge.svg)](https://github.com/anthonyproctor/project-coldfall/actions/workflows/ci.yml)

**Jump to:** [The meter](#what-it-does) · [Install](#install) · [Opening it on macOS 15 and later](#opening-project-coldfall-on-macos-15-and-later) · [Build from source](#install) · [The guide](https://project-coldfall.vercel.app/guide)

### Why it exists

- **The meter.** Live quota for Claude, Codex and Antigravity, side by side, with reset times. When one vendor is far ahead of the other, it says so and names where to send the next task. Click the strip for quota bars, which desk used what, and fourteen days of history. Copilot shows tokens and premium requests but no quota.
- **Desks, not threads.** One desk per specialist. Switch desks and the others keep running. A green dot tells you which one has finished answering; an amber *Needs you*, which one is waiting on you, with the reason beside its name.
- **Answer and review without opening each one.** One window lists every waiting desk with its question and its choices as buttons. Another shows what a desk changed, and sends your comments on it back to the agent.
- **Your own agents, untouched.** Project Coldfall launches the vendor's real CLI in a real terminal, so your agent definitions, hooks, memory files and model pins all still apply. It never reimplements an agent.
- **Yours to leave.** Everything it writes is in two folders, and Settings can list and remove all of it.

> The two L's are pipes. In a shell, `|` feeds one program's output into the next, which is what the bridge does between desks. You type it as `coldfall`; a pipe cannot appear in a command name.

*Previously named Deskwork. The rename was forced by a live 1989 trademark on "Deskworks" in the same software class. Existing installs migrate automatically on first launch, see [the migration notes](#renamed-from-deskwork).*

---

## The idea

Every coding tool picks one of two units of work. VS Code and its descendants treat the **file** as the unit. Zed's agent panel, Copilot and Cursor treat the **thread** as the unit — a conversation starts, does a job, gets thrown away.

Once you have been living in this stuff for a few months, neither fits. You stop having conversations and start keeping **specialists**: one for your infrastructure, one for a particular client, one for your notes. Each has its own system prompt, its own memory on disk, its own pinned model. The session is disposable. The specialist is not — it has been accumulating judgement for months, and you don't re-explain your situation to it.

Project Coldfall calls one of those a **desk**, and makes the desk the unit.

## What it does

**Desks, not threads.** Each desk owns one or more long-lived terminals running the vendor's own CLI. Switching desks swaps which terminal is visible; the rest keep running. Come back an hour later and it is mid-thought where you left it.

**It never reimplements an agent.** Project Coldfall launches `claude`, `codex`, `agy` (Antigravity) or `copilot` in a real pty. Your agent definitions, hooks, memory files and model pins all apply, because nothing is intercepting them. This is the point: ACP-based editors run a Claude Code bundled inside the Agent SDK rather than the CLI on your machine, which is why your own agents do not exist there.

**Drag a file onto a desk and its path is typed.** SwiftTerm has no drag support, so this had to be added — and in a tool built for talking to agents it is not a nicety: showing an agent a screenshot means handing it a path, and there was no way to produce one without leaving the app. Paths are escaped for the shell, so `report (final).pdf` arrives intact.

**Pasting a screenshot works too.** `cmd-ctrl-shift-4` puts an image on the clipboard and nowhere else; paste it into a desk and Project Coldfall writes it to `~/.local/share/coldfall/pasted/` and types that path instead. Pasting text is untouched, and a file copied in Finder still pastes as a path the normal way.

**It tells you when a desk answered.** The point of desks is running several agents at once, which means you are never watching more than one of them — so every desk carries one mark, drawn the same way in the desk list, the tabs and the pane headers. A desk that finishes while you are elsewhere gets a **green dot**. One stopped on a question for you (a permission, a choice) gets an amber **Needs you**. A desk mid-thought shows a still blue ring, and a running desk with nothing new a hollow circle. The Dock icon carries a count of how many are waiting, and the bottom of the window says it in words: *1 needs you · 2 working · 2 done*.

**And why.** Beside a waiting desk's name is the reason in the agent's own words — "wants to use Bash", or the question it asked — and the notification says the same. When a desk is not waiting, that spot shows what the agent says it is working on, taken from its own terminal title. Triage is reading a column, not opening twenty desks.

An agent can say it has finished or needs you, through Coldfall's done hook (Claude Code and Codex, one click in Settings) or the OSC 7501 status protocol, and then that is what turns a desk green or orange. Without either, all that reaches Project Coldfall is bytes on a pty, so "finished" is inferred from bytes stopping for two seconds. Looking at the desk is the only thing that clears the dot — not hovering, not bringing the app forward. A badge that clears itself is worse than none, because you stop trusting it was ever set.

**Groups, tabs, and a list that follows them.** The desk list opens with your groups: a coloured letter, how many of the group's desks are running, and one mark for all of them. Click a group and the list under it shows that group's desks; the desk you are in stays on screen until you pick another (double-click a group to go straight to the desk you used last in it). The tabs over the terminal are every running desk, from every group, so an agent you started is always one click away. Drag a tab to put the row in your own order, and right-click one to keep a few together as a tab group, the way a browser does: a coloured label in front of them that folds them away with a click. Drag a desk onto a group to move it there. The button beside **Desks** flips the list to **By priority** — every running desk from every group under Needs you, Done, Working and Idle, longest wait first — and once more to **All desks**: every desk with its group beside it, the running ones first and then the ones you used last, for when you can't remember where one lives. `opt-cmd-down` / `opt-cmd-up` walk whichever order is showing. Rows only re-sort while the pointer is away from the list, so nothing moves out from under a click.

**Answer waiting desks from one window.** Click *needs you* at the bottom of the window (`opt-cmd-0`) and every desk stopped on a question is listed with the question, what it is about, and its choices as buttons. The choices are read off the desk's own screen, and a button presses its key only if the same question is still there when you click: a prompt that has changed is never answered blind. A desk whose question cannot be read offers *Go to Desk* instead of a guess. Vendors redraw their prompts now and then, so Coldfall keeps a note of which version of each agent it last read choices from, and says when a desk is on one it hasn't.

**See everything at once.** *Activity* (`opt-cmd-a`) takes the reader's place on the right: desks waiting on you with their choices as buttons, desks at work and what each is on, helper agents, and what is left of each plan. Press it again, or open a file, and the reader is back.

**Watch a desk's helpers work.** When a Claude desk hands work to subagents, its pane says "2 helpers working". Click it for each one's task and state, and every step it takes as it takes it.

**Read what a desk changed, and send comments back.** *Changes* (`cmd-shift-g`) lists the files changed in the desk's folder since the last commit, each with its diff. Select lines, write a comment, add as many as you like across files, and send: the agent gets them as one message, each with its file, line and the code it is about. Project Coldfall only reads the repository — nothing is staged, committed or reverted from here. Beside *Uncommitted*, **Last turn** lists only what the agent changed since your last prompt, which is the question for a desk that has run for weeks. When the branch has a pull request, the top of the window says "PR #12 · 2 checks failing", and *Send Failing Checks* asks the agent to find the cause and fix it without pushing; it asks your own `gh`, and only when you open or refresh the window. Turn on *Tell me when a desk's pull request fails a check* (Settings, Agents) and Coldfall asks for you every five minutes, for running desks only: a failing check or a review asking for changes becomes a card in Needs You and a banner, with the failing checks one press from the desk. Dismissed, it stays away until a new commit fails or a review asks again.

**Agents side by side.** Right-click a desk and choose *Open Beside* (or **Desks ▸ Open Beside**, which lists every desk in every group): it appears next to the desk on screen, a whole desk with its own agent, not a pane of the first. Add more and they form a grid, up to twelve. The outline shows which desk your keys go to; click another to move them, and the desk list and the tabs follow the one you are in, so choosing a desk or a tab replaces that one. Drag a desk by its header onto another to make them change places; with two, drag the gap to resize. A desk's close button, or ⌥⌘W, takes it off the screen; it keeps running.

![Three desks side by side, each in its own colour: one asking to run a command, one finished, one working](server/public/img/side.png)

*Every name and file here is made up.*

**Splits, when one terminal is not enough.** `cmd-d` and `cmd-shift-d` give a desk a second pane: the agent in one, a shell in the other to look at what it just did. Pane 0 is the agent and confirms before you close it; the rest are login shells in the same directory and close for free. A desk keeps one axis and stops at four panes, because past that it is a mosaic rather than a workspace. Each pane is a card with its own header — the desk, the agent and folder, the branch when it is not main, how full the conversation is once it passes 60% — and `cmd-shift-return` zooms one pane to fill the desk.

**Peek, and everything from the keyboard.** Option-click a running desk and its screen opens over the one you are on, read-only, so nothing you type lands in the wrong desk; Return goes to it, Escape closes the look. `cmd-p` finds any desk or file by a few letters, and `cmd-shift-p` (or `>` in quick open) lists every menu command with its shortcut. *Not This One Yet* (`ctrl-cmd-u`) sends the desk on screen to the back of the waiting queue, `ctrl-cmd-left` / `ctrl-cmd-right` go back and forward through the desks you have been on, and `cmd-shift-t` restarts the desk you stopped last. Your own shortcuts go in `keys.json` (Settings, General, Edit Shortcuts).

**Notifications that mean something.** When a desk you are not looking at finishes or needs you, Coldfall sends a notification if it is in the background and plays a sound if it is in front. Only on the agent's own word, never a guess from output, nothing from the conversation in the banner, and one alert per finished turn however much the desk prints afterwards. A desk that needs something only you can do (an Allow dialog, a permission prompt, a sign-in) can say so with `coldfall-cli notify --from <desk> "…"`: its words show in Needs You, on the phone page and in the Mac's banner, which it wrote for you to read; a phone's notification still says only that a desk needs you.

**Desks that outlive a quit.** Turn on *Keep desks running when Coldfall quits* (Settings, Desks), or set `keep_running = true` on one desk, and its agent carries on while Coldfall is closed, updating or crashed. Coldfall picks it back up when it opens, with its screen as it was. Quitting asks whether to keep them or end them. A small `coldfall-holder` process holds each one; it starts outside the app's process tree, so nothing that ends Coldfall ends the desks. One catch: once the Coldfall that started a desk has quit, macOS stops that desk's programs reaching devices on your home network (the internet still works). Such a desk shows a crossed-out Wi-Fi, and *Restart Desk* in its right-click menu fixes it. Off by default.

**A held desk in any terminal.** `coldfall-cli attach <desk>` shows a desk that is being kept running in whatever terminal you're in: Terminal, Ghostty, iTerm, or an SSH session from another machine, such as a phone's SSH app over Tailscale. Coldfall's window keeps showing it too; you can type in either, and the agent draws for whichever you typed in last. `Ctrl-\` leaves and the desk carries on. It works for your own account only, the same as the holder itself. A desk kept running from before this version can only be watched this way until it's restarted.

**Shortcuts and Siri.** *Ask a Desk* sends a desk a message and hands back its answer, *Send to a Desk* types without waiting, *Open a Desk* and *Start a Desk* do what they say, and *What Needs Me* lists what is waiting on you by desk name (never what's on their screens). They run inside Coldfall, by the same rules as the CLI: nothing is typed into a desk stopped on a question or into a message you're halfway through, and hidden desks aren't offered. For Siri, the phrase is "What needs me in Project Coldfall". Building them needs Xcode; a build without it has no actions.

**Sleep, for desks you have finished with.** Settings, Agents, *Idle desks* (off until you pick a time): a desk that has finished, been read, and sat untouched that long is put to sleep. Its processes end, its memory comes back, its row shows a moon, and opening it picks the conversation up. Never one that is working, asking, on screen, half typed into, or has a shell split open.

**Schedules.** *Desks ▸ Schedules…*: a prompt sent to a desk at a set time, on the days you name. Each can have a precheck (a command that must succeed first) and a quota line (skip when the vendor is past that much of its week). A run is skipped, and says why, when the desk is asking something, being typed into, or not running. Nothing runs while Coldfall is closed: a time that passes then is recorded as missed, never run late.

**Every past conversation, searchable.** *Desks ▸ Conversations…* (`cmd-shift-h`) lists every conversation Claude Code and Codex have had in the desk's folder, with when, how big, and the first thing you asked. Type to search everything said in them, and resume one in a split beside the desk. *Fork Conversation in a Split* runs the vendor's own fork so you can try something without disturbing the original, and *Hand Off to Another Desk…* passes the end of one desk's screen to another as history, for a desk that is out of context or out of quota; it says how much goes, and asks first.

**The Family Connector, in Needs You.** The Family Connector is a separate menu bar app for asking and answering the people close to you, end to end encrypted, where every send is a press in that app. When it runs and has let Coldfall in, its waiting questions, drafts and new answers show in Needs You. *Draft with Desk* types a short request into a running desk naming the question's id, unsent; the desk reads the question itself through Connector, so someone else's words never become a prompt. *Review and Send* opens Connector's Send window. Coldfall never sends and keeps none of it.

**From your phone, and from scripts.** With *Reach every desk from your phone or another computer* on (Settings, General; off by default), Coldfall serves a small page over Tailscale that works like a chat app. A Claude or Codex desk opens to its conversation, read from the agent's own transcript: what you said in bubbles, its answers formatted, the tools it used folded into one line, a spark while it works, and a question it's stopped on as a card with its choices as buttons. *Screen* shows its live terminal instead, 2000 lines back. The message box sends, attaches photos with **+** (made smaller on the phone, saved in the desk's folder under `.coldfall-photos`, which git ignores, and sent as their paths), and while the agent works with nothing typed it becomes a stop button (Esc, as in Claude). The desk list is a drawer (☰), or a sidebar on an iPad: running desks on top with pinned first, the rest by group (fold a group and it stays folded), with search, *Running* and *Needs me* filters, and the Mac's sort orders (by group, needs me first, most recent, by name). A desk's ••• starts, stops (after asking) or pins it. Requests give up after 12 seconds and say so, so a Mac that stopped answering never freezes the page. The page keeps a short note of what goes wrong on it (its own errors, requests that failed or were slow, moments it stopped running, reloads) and sends it to the Mac, and **Report a problem** (in a desk's ••• or at the foot of the list) sends what you write and a screenshot with it; `coldfall-cli phone-log` reads them. Only the page's own words go, never what a desk said, and they stay on the Mac. It listens only on this Mac's Tailscale address and loopback, and answers nothing but its icon without the secret in the link. Put it behind Tailscale's HTTPS (Settings shows the one command) and a phone can keep it on its Home Screen as an app, and be notified when a desk needs you or finishes while you're away from the Mac: "A desk needs you", never which desk or why. With **Set Up a Phone** in Settings, a phone keeps a passkey for the inbox, and from then on answering, sending, attaching a photo, stopping a turn, starting or stopping a desk from a phone asks for Face ID first (once covers five minutes), so the link alone can't act on a desk. A phone set up that way can also start a **glasses session**: Face ID gives a one-time code that a pair of smart glasses' app types in, and for up to an hour it can send to the desks you mark `glasses = true`, and nothing else (no answering questions or prompts, no starting or stopping). From a shell, `coldfall-cli read <desk>` prints a desk's screen, `send` types into its agent, `wait` returns when its turn ends or it needs you, and `ask` does all three and prints the reply. A send is refused on a desk stopped on a question, so it can never answer a permission prompt. `coldfall-cli wake <desk> --from <desk> "message"` reaches a desk that isn't running: it starts it (picking up its conversation where Coldfall can, and saying which), hands it the message marked as another desk's, prints the reply, and puts it back to sleep if it was off. Each desk says who may wake it (`wake_from` in desks.toml; only the hub unless it says otherwise), wakes are capped per hour and go one step deep, and every wake is a line in `~/.local/share/coldfall/wake/wake.log` without the message. A woken desk gets nothing it doesn't already have: anything that would ask you still asks you.

**Ghostty's terminal, if you want it.** Settings, General, *Terminal* switches desks you start from now on between the classic terminal (SwiftTerm, the default) and Ghostty's, which is faster and draws more of what agents send. Everything else is the same.

**It says why it stopped.** Each start and exit of the app is one line in `~/.local/share/coldfall/exit.log`: a quit and what you answered, the last window closing, or a signal and which process sent it. An app that is told to stop leaves no crash report, so "it just disappeared" used to have no answer.

**A folder tree and a reader, with tabs.** Agents write, you read. Files an agent touches **open themselves** — you cannot pre-open a file when you do not know which one it will edit. Those tabs are transient and render italic, like a preview tab, and recycle past four so a busy desk cannot bury you; clicking one pins it. Each tab watches its file and refreshes in place. PDFs, images and text, with shallow syntax highlighting. The reader stays small: **Edit** on a tab is a plain code editor for changes by hand (⌘S saves, and a file a desk changed meanwhile is never overwritten without asking), and **Open in Editor** hands anything bigger to your code editor.

**A meter that spans vendors.** The strip along the bottom shows how much of each vendor's plan you have left, side by side:

```
codex wk 19% → mon 8pm · 5h 0%     claude wk 3% → sat 11am · 5h 3%
```

Each vendor gives this up differently, so Project Coldfall meets each where it is. **Codex** and **Antigravity** are asked every ten minutes through their own command line tools (`codex app-server`, `agy usage --json`), which costs no tokens and needs nothing set up. **Claude** tells only its statusline, so Project Coldfall offers to *be* that statusline — a recorder captures the numbers and then chains to whatever statusline you already had, printing its output unchanged. **Anything else** can join by dropping `~/.local/share/coldfall/limits/<vendor>.json`; no code change needed.

With real quota on both sides the router stops guessing from token share and says the actionable thing: *"claude 84% used, codex only 19% — send the next one to codex."* It stays quiet when there is no real gap.

Click the strip (or `cmd-shift-u`) for the detail: quota bars per vendor, which desk ate what, and a fourteen-day history split by vendor.

**A tree you can rearrange.** Drag files into folders, Finder-style, including from Finder itself. Moving files is the one destructive thing the window can do, so it names what moves and where before doing it, refuses a folder into its own subtree, never overwrites on a name collision, and `cmd-z` puts the last move back. Agents are writing in that tree — a silent move is how you lose work you cannot find again.

**Desks it finds for you.** Agent definitions in `.claude/agents` and `.github/agents` are offered as desks, one click each — creating an agent surfaces a desk. So are **Codex profiles** from `~/.codex/config.toml`, because Codex has no agent definitions; its analogue is a named profile selected with `-p`, and Project Coldfall labels them as profiles rather than pretending they are the same thing. So are hosts from `~/.ssh/config`: a remote box is exactly what a desk is for, and it connects by alias so ssh applies your own identity files and jump hosts. And so are the machines on your Tailscale network, each shown with its system and whether it is online; Coldfall only reads `tailscale status` and changes nothing there.

Each desk shows which vendor is behind it, and each runtime can have a **home** — the general desk it opens on and where vendor-owned work gets routed. A Claude home and a Codex home coexist.

**A cross-vendor bridge.** Put a question to an agent from a different company and get an answer back with the whole conversation as context, or fan the same question across a dozen directories at once and get one reconciled reply. It is a mailbox, not a protocol — see below.

## Requirements

- macOS 13 or later
- A Swift toolchain. **Xcode is not required**; Command Line Tools is enough:
  ```sh
  xcode-select --install
  ```
- At least one agent CLI, though the app opens fine without any: Claude Code, Codex, Antigravity CLI, GitHub Copilot CLI, Grok CLI, or Ollama for a local model

## Install

Three ways. One line in Terminal, download the app, or build it yourself.

**One line.** This asks GitHub for the latest release, checks the zip against the SHA-256 GitHub publishes and the app's signature, puts it in Applications, and opens it. It installs nothing if a check fails, and run again, it updates. A file fetched by curl isn't marked as downloaded, so macOS doesn't stop the first launch. [Read the script](server/public/install.sh) first; [the install page](https://project-coldfall.vercel.app/install) has more.

```sh
curl -fsSL https://project-coldfall.vercel.app/install.sh | bash
```

**Download.** Get `Project-Coldfall.app.zip` from [Releases](https://github.com/anthonyproctor/project-coldfall/releases), unzip it, and drag it to Applications. It is not signed or notarized yet, so macOS blocks the first launch. The next section walks through it.

**Build from source.** No Xcode needed, only the Command Line Tools:

```sh
git clone https://github.com/anthonyproctor/project-coldfall
cd project-coldfall
./scripts/build-app.sh          # builds ~/Applications/Project Coldfall.app
open ~/Applications/"Project Coldfall.app"
```

Pass a directory to put it elsewhere: `./scripts/build-app.sh /Applications`. An app you build on your own Mac is not quarantined, so it opens without the steps below.

### Opening Project Coldfall on macOS 15 and later

The download is not notarized. Nobody has paid Apple for a Developer ID for it yet, so on first launch macOS says it could not verify the app is free of malware. That is Gatekeeper telling the truth about the signature, not a finding about the code. Since macOS 15 (Sequoia), the old right-click and Open shortcut no longer gets past it. Do this once:

1. Double-click Project Coldfall in Applications. macOS shows the warning. Click **Done**.
2. Open **System Settings**, then **Privacy & Security**.
3. Scroll down to the **Security** section. You will see a line saying Project Coldfall was blocked, with an **Open Anyway** button. Click it.
4. Confirm in the dialog that appears by clicking **Open**. macOS may ask for your password or Touch ID.

After that it opens normally. These are Apple's own steps, described at [support.apple.com/102445](https://support.apple.com/en-us/102445). If you would rather use Terminal, this does the same thing:

```sh
xattr -d com.apple.quarantine "/Applications/Project Coldfall.app"
```

The most careful path is to build from source, above. The code is right here to read.

### Checking your download

Each release page lists a SHA-256 digest next to the zip under Assets. To check that the file you downloaded is the file that was published, run this and compare the output to that digest:

```sh
shasum -a 256 ~/Downloads/Project-Coldfall.app.zip
```

If the two strings differ, do not open it, and please [open an issue](../../issues/new/choose).

First launch opens Welcome, in two steps. The first shows how you use AI today, from the same look as `coldfall-cli checkup` below: which agent tools you use and how much, what you've built on them, and a summary you can copy to share. The second offers your first desk, made for how you work: a folder you already use, the agents you've built (you pick which), or a new job in its own folder under `~/Coldfall`. One is ticked to start; there is never a desk for every tool installed. If you have no agent tool yet, it asks which plan you pay for (Claude, ChatGPT, Gemini, Copilot, or nothing, for a free local model) and shows just that tool's install step, with **Check again** to pick it up without a relaunch. **Not now** leaves a plain terminal desk. **Show Welcome** in the menus opens it again later, to add desks the same way. Someone new to agents can start in the **simple window** (View ▸ Simple Window): just the desk list, with **New desk**, and the desk itself, with the tabs, groups, file explorer, reader and usage meter out of the way until they want them.

`coldfall-cli checkup` looks at how this Mac already uses AI and suggests where to start: which agent tools are installed and which you actually use (how often, in how many folders), what you've built on top (custom agents, skills, commands, MCP servers, instruction files), chat apps, editor add-ons and local models. It only counts and dates things. It never opens a conversation, a prompt, a file's contents, browser history or anything holding a key, and folders that agents only pass through (second opinions, scripts in temporary folders) don't count. `--share` prints a version with counts and the profile only, no folder, agent or desk names, and copies it so you can send it.

`coldfall-cli` ships inside the bundle at `Project Coldfall.app/Contents/MacOS/coldfall-cli` — the core, headless, JSON on stdout. See [docs/FORMATS.md](docs/FORMATS.md).

To run it as a plain binary during development: `cd app && swift build -c release && .build/release/Coldfall`.

## Configure

Settings (`cmd-,`) covers everything. If you would rather edit the file, it lives at `~/.config/coldfall/desks.toml` and remains the source of truth:

```toml
[desk.shell]
# A plain shell first, so opening the app costs nothing.
command = "exec zsh -l"
cwd = "~"

[desk.api]
group   = "work"          # desks are not a flat list
agent   = "backend"       # an agent profile the CLI already knows
runtime = "claude"        # claude | codex | antigravity | copilot | grok | ollama
cwd     = "~/src/api"

[desk.api-docs]
group   = "work"
runtime = "claude"
cwd     = "~/src/api"
mcp_off = ["browser"]     # MCP servers from ~/src/api/.mcp.json this desk doesn't start

[desk.side]
runtime = "claude"
account = "~/.claude-second"  # a second Claude login: first start asks you to sign in
cwd     = "~/src/side"

[desk.review]
group   = "work"
runtime = "codex"         # a second vendor, kept for cross-checking
cwd     = "~/src/api"

[desk.local]
runtime = "ollama"        # runs on your machine; nothing leaves it
model   = "llama3"
cwd     = "~/src/api"

[desk.notes]
# `command` is the escape hatch: run anything verbatim. A wrapper script of
# your own, or a model on another box:
#   command = "ssh box 'ollama run llama3'"
command = "~/bin/desk notes"
cwd     = "~/notes"
```

**Leaving.** Coldfall launches the vendors' CLIs and never replaces them, so nothing it does is load-bearing for your agents. Everything of its own is in `~/.config/coldfall` and `~/.local/share/coldfall`. What it changes in your agents' own settings is what you turned on: live limits set `statusLine` in a Claude account's `settings.json`, the done hook adds entries to Claude's `settings.json` and Codex's `hooks.json`, and the edit guard adds two to Claude's `settings.json`. **Settings ▸ General ▸ Remove Project Coldfall's Files…** lists all of it with sizes, puts the statusline back, takes those hooks out and leaves yours, and deletes the two folders; then quit and drag the app to the Trash.

**Pick up where you left off, or start clean.** A desk picks up its conversation by default. When a big one (150K tokens or more) has sat for an hour, opening the desk also offers a clean start, since the first message would re-send all of it at cache-rebuild prices. Stopping a Claude desk offers **Wrap Up & Stop**, in one click: the desk saves what matters to its own notes, says so, and is stopped. If something should keep running, or a save failed, it stays open and Needs You says why. Next time the clean start is the suggestion, with the next step typed in for you to send. Nothing is deleted either way. Settings, Desks turns the question off everywhere; right-click a desk to turn it off for that desk (`always_resume = true`). A desk that runs its own script can say how to start fresh, and what its conversation is called if that isn't the desk's name:

```toml
[desk.cpa]
command      = "~/bin/desk money"
fresh        = "~/bin/desk money new"   # how this script starts a new conversation
conversation = "money"                 # the title its conversation carries
```

**Weekly budgets.** `budget = 50` on a Claude desk is a dollar budget for the week. Its row turns orange at 80% and red when it's over; nothing is stopped.

**Two Claude accounts.** `account` names a folder for Claude Code to keep a second login in (it's passed as `CLAUDE_CONFIG_DIR`). The desk resumes from that account's conversations, the meter counts it separately as `claude-second` (named after the folder), and agent mail and fan out can send a question to it, so one plan can hand work to the other. Its live limits need their own recorder: Settings, Runtimes, **Turn on live limits for claude-second**.

**Trimming MCP servers.** Every Claude desk starts every MCP server in its folder's `.mcp.json`, and every Codex desk every server in `~/.codex/config.toml`, each a separate process with its own memory. Right-click a desk and choose **MCP Servers…** to switch off the ones it doesn't need; it's saved as `mcp_off`. For Claude, claude.ai connectors and plugins aren't affected. A desk with its own command gets the choice in `COLDFALL_CLAUDE_SETTINGS`, and passes it on with one line in its script:

```sh
if [ -n "${COLDFALL_CLAUDE_SETTINGS:-}" ]; then set -- "$@" --settings "$COLDFALL_CLAUDE_SETTINGS"; fi
```

## Look

VS Code Dark Modern and Light Modern, JetBrains Mono at 14, block cursor, and real padding between the text and the frame. Project Coldfall exists because a terminal was not good enough, so this is not a cosmetic concern — it is most of the product.

**The chrome and the terminal are one theme, not two.** A Gruvbox terminal inside a stock-grey AppKit sidebar looks like two programs sharing a window. The sidebar, file tree, reader and status strip all take their colours from the same skin the terminal does.

**Themes.** Settings ▸ Appearance shows each theme as a small picture of itself; click one and the window, every desk's terminal and the phone page change together. *Coldfall* is the default (VS Code's Modern colours). *Graphite* is near-black graphite with no colour accent, and white and cool grey by day, after the Carbone theme for Claude by Julien Design Craft (MIT). *Carbon* is IBM's Carbon Design System (Gray 100 at night, Gray 10 by day, Apache 2.0), drawn in IBM Plex Mono when it's installed. Gruvbox has both modes; Nord and Solarized are dark only and stay dark rather than inventing a light variant.

It **follows the system** light/dark switch by default, repainting live — including the terminals, which hold concrete colours rather than semantic ones and so do not follow on their own. Pin it if you would rather it stayed put; a terminal you read all day is not something everyone wants flipping at sunset.

The unfocused pane dims rather than relying on the focus ring alone: the eye finds the bright pane without hunting for a border.

**Give a desk its own colour** (right-click, Colour, or `color = "teal"` in desks.toml) and its pane takes that colour as an outline, a tinted header and a faint wash on the terminal, with a matching line under its tab and a bar on its row. With a dozen agents open, the expensive mistake is typing into the wrong one; a colour makes "which one am I in" something you see rather than read.

A desk's vendor shows as a letter on the vendor's colour. Put `claude.png`, `codex.png` and so on in `~/.config/coldfall/icons/` and the desk list, tabs and pane headers show those pictures instead, as in the screenshot above; the logos are the vendors' own and do not ship with Project Coldfall.

```toml
[theme]
palette   = "graphite"    # vscode | graphite | carbon | gruvbox | nord | solarized
mode      = "system"      # system | light | dark
font      = "JetBrainsMono Nerd Font Mono"
size      = 14
padding_x = 12
padding_y = 10
```

`vscode` and `gruvbox` have both a light and a dark skin. `nord` and `solarized` are dark only and stay dark in light mode rather than inventing a light variant badly.

A font that is not installed falls back to the next one that is, and an unrecognised palette falls back to the default. Neither can produce an empty pane.

## Keys

| | |
|---|---|
| `cmd-1` … `cmd-9` | jump to a desk |
| `cmd-0` | the desk that has waited longest |
| `opt-cmd-0` | Needs You: answer waiting desks from one window |
| `opt-cmd-a` | Activity on the right, or back to the reader |
| `opt-cmd-down` / `opt-cmd-up` | next / previous desk, in the order shown |
| `ctrl-cmd-left` / `ctrl-cmd-right` | back / forward through the desks you have been on |
| `ctrl-cmd-u` | Not This One Yet: this desk to the back of the waiting queue |
| `cmd-p` / `cmd-shift-p` | quick open / every command |
| `cmd-shift-h` | Conversations: search and resume past ones |
| `cmd-shift-t` | restart the desk you stopped last |
| `opt-cmd-w` | take the desk you are in off the screen (it keeps running) |
| `cmd-shift-g` | Changes: what this desk changed |
| `cmd-d` / `cmd-shift-d` | split the desk right / down |
| `cmd-shift-return` | zoom a pane to fill the desk |
| `cmd-w` | close the focused pane |
| `cmd-[` / `cmd-]` | move between panes |
| `cmd-r` | refresh the folder tree |
| `cmd-z` | undo — the last file move, or your typing if you are in a text field |
| `cmd-shift-a` | agents |
| `cmd-t` | move the tree above or below the desk list |
| `cmd-shift-u` | usage detail |
| `cmd-shift-m` | agent mail |
| `cmd-,` | settings |
| `cmd-opt-shift-u` | update Project Coldfall from source |

Right-click a group to rename it or sort its desks; drag it to reorder.

## The bridge is a mailbox, not a protocol

Two agents from different companies hand work back and forth through an **append-only markdown thread**. A wire protocol is the obvious design and the wrong one:

- **Vendor-agnostic.** Anything with a headless mode can join. No adapter, no SDK, no coupling to anyone's release train.
- **The thread is the context.** Every headless invocation starts with no memory, so the file carries the conversation. This is why it appends and never replaces — overwriting a thread once destroyed a long exchange by replacing it with an answer from a session that had never read it.
- **Inspectable.** The exchange is a file you can read, diff and keep.
- **The responder cannot write**, enforced by the vendor's own flag rather than asked for politely: `claude -p --permission-mode plan`, `codex exec --sandbox read-only`. Where a vendor offers no such flag, the prompt asks it to change nothing, in agent mail and in every fan-out slice and merge, and Project Coldfall says so in the interface instead of implying a guarantee it cannot make.

### Read-only is not private

This is the part worth reading twice. Those flags stop the other vendor **writing**. They do nothing about **reading**. A responder runs with a working directory, and it can read every file underneath it — in testing, a single review sent Codex grepping through the entire workspace, transcripts included.

So the directory you point it at is a privacy boundary, not a convenience. Project Coldfall shows you that path before you send, and asks once per vendor per launch to confirm it. Narrow it with `scope`:

```toml
# ~/.config/coldfall/bridge.toml
scope = "~/src/api"     # the responder sees only this, not your whole home
```

If the tree holds anything you would not hand to that vendor, set `scope` before you send.

**Or send it to a local model instead.** `ollama` is a first-class runtime, and a local responder reads your files without anything leaving the machine. The panel says which you are talking to, and only asks you to confirm exposure for the hosted ones — because for a local one there is none.

### Fanning out

The mailbox does one question and one answer, which is right for a second opinion and wrong for a review. **Fan out…** asks the same question of several directories in parallel, then once more with every answer as context — that last step is the deliverable, because N opinions you have to reconcile yourself is worse than none.

A run is a directory of ordinary threads, not a graph in a config file:

```
mail/fanout-2026-09-20-143022-review/
  00-ask.md          the question, and what it was sliced across
  01-src-api.md      one thread per slice, same format as any other
  02-src-web.md
  merge.md           every answer as context, one reconciled reply
```

Two things make this worth doing here rather than in an orchestration framework:

- **It knows what it costs.** N slices is N+1 invocations, and Project Coldfall is the only thing in the loop reading your real remaining quota. The sheet prices the run before you press Run, refuses outright when the week cannot pay for it, and names a vendor with room instead. It never moves the work for you — that is a decision, not an optimisation.
- **It exposes less, not more.** One responder pointed at a whole tree reads everything. Twelve responders each pointed at one subdirectory read one twelfth each. Slicing tightens the privacy boundary described above.

Build output, `node_modules`, `.git` and friends are skipped; a slice spent being told there is nothing in `node_modules` is a wasted invocation.

Threads land in `~/.local/share/coldfall/mail/`. If you already have a handoff script, point Project Coldfall at it in `~/.config/coldfall/bridge.toml` and it will use yours instead.

## Status, honestly

It runs and it is useful. It is also early.

Working: desks that resume their conversation, groups and tabs, the priority list, up to twelve desks side by side, answering waiting desks from one window, one view of everything going on, watching a desk's helper agents, a changes view with comments back to the agent, desks that keep running after a quit, schedules, conversation search, sleep for idle desks, the folder tree, the reader, the bridge, the cross-vendor meter, per-desk MCP servers, settings, first run.

Not built yet:

- The changes view is read-only: no staging, committing or reverting from it.
- No syntax highlighting.
- Live quota works for Claude, Codex and Antigravity. Copilot shows tokens and premium requests but no quota.

## Updating

`cmd-opt-shift-u`. Project Coldfall pulls, rebuilds from source and relaunches itself — no terminal, no remembering three commands. It records where it was built from at build time rather than guessing, so a bundle shipped without source says so instead of inventing a path.

A failed build never relaunches. The running app stays exactly as it was and the log tells you why.

**A relaunch is not free**, and the update window says so before you press it: it names the desks about to end. A desk Project Coldfall starts itself picks its conversation back up when you reopen it; a desk with its own command runs that command again. Either way, whatever a desk was in the middle of stops.

## What Coldfall sends

Once a day, Project Coldfall checks for updates. That check sends three things and nothing else:

- a random ID made on your Mac the first time the app runs,
- the app's version (a build from source is reported as, say, `v0.3.0-dev`, without its commit),
- your macOS version.

The reply names the latest release, and the title strip shows a link when one is newer than yours. Nothing downloads on its own.

It never sends your desks, their names, paths, files, conversations or anything you type. The server keeps no list of IDs: each is added to a daily estimate of unique installs (a HyperLogLog, which can count values but cannot give them back) and thrown away. Its code is in [`server/`](server), so you can read exactly what happens to those three things.

It's on by default. A new install describes it on the Welcome screen, with a switch, before the first check. Turn it off any time in **Settings ▸ Updates**; off means no request at all.

If you turn on *Tell me when a desk's pull request fails a check*, Coldfall runs your own `gh pr view` in each running desk's folder every five minutes. That is GitHub's own command line tool, signed in as you, asking GitHub about that branch, exactly as if you had typed it; Coldfall adds nothing to it. Off, it never runs.

If you turn on *Check my Claude setup when Claude Code updates* (Settings, Agents), Coldfall reads your Claude settings, hooks and memory index, this week's conversation files and the release notes Claude Code already keeps on your Mac, and puts what it finds on a card in Needs You. It asks `claude` for its version and nothing else, uses no tokens, sends nothing and changes nothing.

If Codex or Antigravity is installed, Coldfall runs its command line tool every ten minutes to ask how much of your plan is left. The tool, signed in as you, asks its own vendor; Coldfall adds nothing to the question and keeps the answer on your Mac.

Phone notifications are the only other thing that leaves your Mac, and they are off until you turn them on in **Settings ▸ General**. With them on, Coldfall sends each notification to the push service your phone's browser named when you subscribed (Apple's, Google's, Mozilla's or Microsoft's, and no other address). The message is encrypted for that phone, so the service carrying it can't read it, and it holds only the words it shows (a desk needs you, or a desk is done), the inbox link for that desk, and how many desks are waiting. Nothing goes through a server of this project.

## Tests

```sh
cd app && swift build -c release && ./.build/release/coldfall-test
```

Plain executable, not XCTest — XCTest ships with Xcode, and this project builds on Command Line Tools alone. A suite that reintroduced a 15GB dependency would defeat the point.

Every test is a regression for a fault that actually shipped, not an invented case.

## Contributing

**Changed something to fit how you work? Show us, even if it's messy.** Everyone uses AI differently, and what you changed says more than a feature request. Push it to your fork and post a link in [Discussions](../../discussions), or just describe it. It doesn't have to be finished, and you don't have to open a pull request.

Bugs and features in [Issues](../../issues/new/choose); ideas, questions and polls in [Discussions](../../discussions). **👍 on an issue is the vote** — priorities are ranked by reactions, and every priority in the roadmap is currently one person's guess.

Security touching process execution, file access, the phone inbox or the bridge goes to a private advisory rather than an issue: [SECURITY.md](SECURITY.md) says how, and what counts.

See [CONTRIBUTING.md](CONTRIBUTING.md), which includes the five AppKit and parsing traps that have each already cost an hour.

## Reading

- [DESIGN.md](DESIGN.md) — the thesis, why existing tools cannot host it, the architecture, the milestones
- [ROADMAP.md](ROADMAP.md) — what is next, what is deliberately not being built, and what would change the plan
- [spikes/terminal-throughput/RESULT.md](spikes/terminal-throughput/RESULT.md) — the measurement behind choosing SwiftTerm over writing a renderer

## Built on

[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the terminal, PDFKit for the reader.

[Ghostty](https://ghostty.org)'s terminal (libghostty, MIT) is the second engine, chosen in **Settings ▸ General ▸ Terminal**; SwiftTerm stays the default while it proves itself. It is faster and draws more of what agents send. Ghostty runs the program itself and offers no view of its output, so a Ghostty desk always runs through Coldfall's holder, which gives Coldfall a copy of what the agent writes and what is typed; the desk's state comes from that copy by the same rules as any other desk. Release builds carry it. Building from source includes it only after `scripts/ghostty-kit.sh` has built the library (it needs Zig and Apple's Metal toolchain); without that the app builds with SwiftTerm alone.

The glasses' app at `/glasses/` carries Even Realities' [Even Hub SDK](https://www.npmjs.com/package/@evenrealities/even_hub_sdk) (MIT), version 0.0.16 as published, so it can draw on Even G2 glasses. It makes no network requests of its own. To use it, turn on developer mode in Even's app, give its permissions your own Tailscale address (that stays on your phone, not in this repo), open Coldfall's inbox link inside Even's app once, then go to `/glasses/` there.

## Renamed from Deskwork

This project was called Deskwork until 20 September 2026. The name had to go: a live federal registration for `DESKWORKS`, held since 1989 for "computer programs for … personal productivity services", sits in the same class, and singular and plural forms are routinely treated as the same mark.

**If you ran Deskwork, you do not need to do anything.** On first launch, Project Coldfall moves `~/.config/deskwork` and `~/.local/share/deskwork` to their `coldfall` equivalents and leaves a symlink at each old path.

The symlinks matter. Deskwork could install itself as Claude Code's statusline, which put the path `~/.config/deskwork/statusline-recorder.sh` into `~/.claude/settings.json`. Renaming the directories outright would have broken that statusline in every Claude Code session on the machine, silently. With the links in place, every existing reference keeps working and nothing outside the app has to change.

If both old and new directories already exist — you ran the new build, then the old one — neither is touched and the app says so rather than guessing which to keep.

To undo: `rm` the two symlinks and `mv` the directories back.

## License

MIT. See [LICENSE](LICENSE).
