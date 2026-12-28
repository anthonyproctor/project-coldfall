import Foundation

/// A warning before one desk edits a file another desk has just changed.
///
/// Most desks can share one folder (on the Mac this was written for, 28 of 29
/// ran in the same workspace), so two agents can work on the same file
/// without knowing it, and the second quietly undoes the first. Agent Hub
/// (github.com/ichikuruma22-star/agent-hub) handles this with claims checked
/// before every edit; this is the lighter version of that idea.
///
/// Claude Code runs a hook before and after each edit (Edit, Write,
/// MultiEdit, NotebookEdit). After one, the hook writes a line saying which
/// desk changed which file. Before one, it looks for another desk's edit of
/// the same file in the last half hour, newer than this desk's own last edit
/// of it. If there is one, the edit is held back once with a message to the
/// agent naming the desk and saying to look at what changed first; trying
/// again goes through. So it's a warning that the agent can't miss, never a
/// lock that leaves two desks stuck.
///
/// Like the done hook: a shell script that appends to a file on this Mac and
/// sends nothing anywhere, only for desks Coldfall started (`CLAUDE_DESK`),
/// installed only when the person turns it on in Settings.
public enum EditGuard {
    /// How Coldfall's entries are recognised in a settings file.
    public static let marker = "edit-guard.sh"
    /// The tools that change files.
    public static let matcher = "Edit|Write|MultiEdit|NotebookEdit"
    /// How recent another desk's edit must be to warn about.
    public static let window = 1800
    public static var scriptPath: String { (Limits.configDir as NSString).appendingPathComponent(marker) }
    /// Which desk owns which folder: `"<folder>" = "<desk>[, <desk>…]"`, one per line.
    public static var ownersPath: String { (Limits.configDir as NSString).appendingPathComponent("owners.toml") }
    static let events: [(String, String)] = [("PreToolUse", "pre"), ("PostToolUse", "post")]

    /// The script. `$1` is pre or post; the hook's JSON comes on stdin. Exit
    /// code 2 with a message on stderr is how a Claude Code hook stops a tool
    /// call and tells the agent why. `COLDFALL_DATA_DIR` is for tests.
    public static var script: String {
        #"""
        #!/bin/sh
        # Installed by Project Coldfall. Warns a desk's agent before it edits a file
        # another desk changed in the last half hour. Appends one line per edit to a
        # file on this Mac; sends nothing anywhere. Turn it off in Coldfall's Settings,
        # Agents, or remove it from the "hooks" in your Claude settings.
        [ -n "$CLAUDE_DESK" ] || { cat >/dev/null; exit 0; }
        input=$(cat)
        # The first file_path (the tool's own): a file being written can contain the words too.
        path=$(printf '%s' "$input" | tr '\n' ' ' | grep -oE '"(file_path|notebook_path)"[[:space:]]*:[[:space:]]*"[^"\\]*"' | head -n 1 | sed -E 's/.*:[[:space:]]*"(.*)"$/\1/')
        [ -n "$path" ] || exit 0
        desk=$(printf '%s' "$CLAUDE_DESK" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')
        dir="${COLDFALL_DATA_DIR:-$HOME/.local/share/coldfall}"
        log="$dir/edits.log"
        now=$(date +%s)
        mkdir -p "$dir"
        case "$1" in
          post)
            printf '%s %s %s\n' "$now" "$desk" "$path" >> "$log"
            if [ "$(wc -c < "$log")" -gt 524288 ]; then tail -n 2000 "$log" > "$log.$$" && mv "$log.$$" "$log"; fi
            exit 0 ;;
          pre) ;;
          *) exit 0 ;;
        esac
        # Folder owners (owners.toml): a desk editing in a folder another desk
        # owns is warned once for each file. The longest folder that holds the
        # file decides; an owner's list is desk names joined by commas.
        own="${COLDFALL_OWNERS:-$HOME/.config/coldfall/owners.toml}"
        if [ -f "$own" ]; then
          owners=$(awk -v p="$path" -v home="$HOME" '
            /^[[:space:]]*"/ {
              line = $0; sub(/^[[:space:]]*"/, "", line)
              k = line; sub(/".*$/, "", k)
              v = line; sub(/^[^"]*"[[:space:]]*=[[:space:]]*"/, "", v); sub(/".*$/, "", v)
              if (substr(k, 1, 2) == "~/") k = home substr(k, 2)
              sub(/\/$/, "", k)
              if ((p == k || substr(p, 1, length(k) + 1) == k "/") && length(k) > best) { best = length(k); who = v }
            }
            END { print who }' "$own")
          if [ -n "$owners" ]; then
            mine=$(printf '%s' "$owners" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -cx "$desk")
            if [ "$mine" = 0 ]; then
              omark="$dir/edit-warned/$desk-own-$(printf '%s' "$path" | cksum | cut -d' ' -f1)"
              if [ ! -f "$omark" ]; then
                mkdir -p "$dir/edit-warned"; : > "$omark"
                first=$(printf '%s' "$owners" | cut -d, -f1 | sed 's/[[:space:]]//g')
                echo "Coldfall: $path is in a folder the \"$first\" desk owns. Unless this change is yours to make, leave it to that desk (or ask it with coldfall-cli). To go ahead, make the edit again: this note shows once for each file." >&2
                exit 2
              fi
            fi
          fi
        fi
        [ -f "$log" ] || exit 0
        found=$(tail -n 2000 "$log" | awk -v p="$path" -v me="$desk" -v now="$now" -v w=__WINDOW__ '
          { t = $1; d = $2; f = $0; sub(/^[^ ]+ [^ ]+ /, "", f)
            if (f == p && now - t <= w) last[d] = t }
          END { mine = (me in last) ? last[me] : 0; bt = 0
                for (d in last) if (d != me && last[d] + 0 > mine + 0 && last[d] + 0 > bt) { bt = last[d] + 0; bd = d }
                if (bt > 0) print bt, bd }')
        [ -n "$found" ] || exit 0
        at=${found%% *}; other=${found#* }
        mark="$dir/edit-warned/$desk-$(printf '%s' "$path" | cksum | cut -d' ' -f1)"
        # Warned about this change already: this try goes through.
        if [ -f "$mark" ] && [ "$(cat "$mark")" = "$at" ]; then exit 0; fi
        mkdir -p "$dir/edit-warned"; printf '%s' "$at" > "$mark"
        mins=$(( (now - at) / 60 ))
        case $mins in 0) ago="just now" ;; 1) ago="a minute ago" ;; *) ago="$mins minutes ago" ;; esac
        echo "Coldfall: the \"$other\" desk edited $path $ago and may still be working on it. Check what it changed (git diff, or read the file again) before editing, so neither desk undoes the other's work. To go ahead, make the edit again: this warning shows once for each change." >&2
        exit 2
        """#.replacingOccurrences(of: "__WINDOW__", with: String(window))
    }

    @discardableResult
    public static func writeScript(to path: String = EditGuard.scriptPath) -> Bool {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard (try? script.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return true
    }

    /// Bring an installed script up to this version's. Only if it's there.
    @discardableResult
    public static func refreshScript(path: String = EditGuard.scriptPath) -> Bool {
        guard let old = try? String(contentsOfFile: path, encoding: .utf8), old != script else { return false }
        return writeScript(to: path)
    }

    static func has(_ rules: [[String: Any]]) -> Bool {
        rules.contains { rule in
            (rule["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains(marker) == true }
        }
    }

    /// Claude Code's settings with Coldfall's two entries added, every other
    /// hook left alone; nil when they were already there.
    public static func adding(to json: [String: Any], script: String) -> [String: Any]? {
        var j = json
        var hooks = j["hooks"] as? [String: Any] ?? [:]
        var changed = false
        for (name, arg) in events {
            var rules = hooks[name] as? [[String: Any]] ?? []
            if has(rules) { continue }
            rules.append(["matcher": matcher, "hooks": [["type": "command", "command": "\(Shell.quote(script)) \(arg)"]]])
            hooks[name] = rules
            changed = true
        }
        guard changed else { return nil }
        j["hooks"] = hooks
        return j
    }

    /// Coldfall's entries taken out, and any rule or event left empty; nil
    /// when there were none.
    public static func removing(from json: [String: Any]) -> [String: Any]? {
        guard var hooks = json["hooks"] as? [String: Any] else { return nil }
        var changed = false
        for (name, _) in events {
            guard let rules = hooks[name] as? [[String: Any]] else { continue }
            var kept: [[String: Any]] = []
            for var rule in rules {
                let hs = rule["hooks"] as? [[String: Any]] ?? []
                let left = hs.filter { ($0["command"] as? String)?.contains(marker) != true }
                if left.count != hs.count { changed = true }
                if left.isEmpty, !hs.isEmpty { continue }
                rule["hooks"] = left
                kept.append(rule)
            }
            if kept.isEmpty { hooks.removeValue(forKey: name) } else { hooks[name] = kept }
        }
        guard changed else { return nil }
        var j = json
        if hooks.isEmpty { j.removeValue(forKey: "hooks") } else { j["hooks"] = hooks }
        return j
    }

    public static func installed(in json: [String: Any]) -> Bool {
        let hooks = json["hooks"] as? [String: Any] ?? [:]
        return events.allSatisfy { has(hooks[$0.0] as? [[String: Any]] ?? []) }
    }

    /// Whether it's on in the default account's Claude settings.
    public static var isInstalled: Bool {
        guard let j = DoneSignal.readJSON(NSString(string: "~/.claude/settings.json").expandingTildeInPath) else { return false }
        return installed(in: j)
    }

    /// Whether any Claude account desks use has an entry of Coldfall's left,
    /// even one of the two: what removing Coldfall's files has to take out.
    public static func installedAnywhere(desks: [Desk], home: String = NSHomeDirectory()) -> Bool {
        DoneSignal.claudeSettings(desks: desks, home: home).contains { s in
            guard FileManager.default.fileExists(atPath: s), let j = DoneSignal.readJSON(s) else { return false }
            return removing(from: j) != nil
        }
    }

    /// Turn it on in each Claude account desks use. One line per file.
    @discardableResult
    public static func install(desks: [Desk], home: String = NSHomeDirectory(),
                               script: String = EditGuard.scriptPath) -> [String] {
        guard writeScript(to: script) else { return ["Could not write \(script)"] }
        var log: [String] = []
        for s in DoneSignal.claudeSettings(desks: desks, home: home) {
            guard FileManager.default.fileExists(atPath: (s as NSString).deletingLastPathComponent) else { continue }
            guard let j = DoneSignal.readJSON(s) else { log.append("Left \(s) alone: it isn't valid JSON."); continue }
            guard let next = adding(to: j, script: script) else { log.append("Already on in \(s)"); continue }
            log.append(DoneSignal.writeJSON(next, to: s) ? "Turned on in \(s)" : "Could not write \(s)")
        }
        return log
    }

    /// Take it out of every Claude account's settings and delete the script.
    @discardableResult
    public static func uninstall(desks: [Desk], home: String = NSHomeDirectory(),
                                 script: String = EditGuard.scriptPath) -> [String] {
        var log: [String] = []
        for s in DoneSignal.claudeSettings(desks: desks, home: home) {
            guard FileManager.default.fileExists(atPath: s), let j = DoneSignal.readJSON(s),
                  let next = removing(from: j) else { continue }
            log.append(DoneSignal.writeJSON(next, to: s) ? "Removed from \(s)" : "Could not write \(s)")
        }
        try? FileManager.default.removeItem(atPath: script)
        return log
    }
}
