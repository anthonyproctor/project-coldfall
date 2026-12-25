import Foundation

/// A fix for a shell command that just failed, offered in grey under the
/// pane for Tab to put on the line (never run by itself).
///
/// Coldfall's shells report a failed command through a small zsh hook
/// (`zshenv`, below): OSC 7502 with the exit status, the command, the
/// folder and PATH. The app reads what the command printed off the screen
/// and asks `suggest`. Rules only, in the spirit of thefuck: a mistyped
/// program, a git or gh near miss, cd into a folder spelled wrong, mkdir
/// without -p, a script that isn't executable, a command that needs sudo.
/// Nothing leaves the Mac.
public enum CommandFix {
    /// What the shell reported about a failed command.
    public struct Report: Equatable {
        public let status: Int
        public let command: String
        public let cwd: String
        public let path: String
        public let aliases: [String]
        public init(status: Int, command: String, cwd: String, path: String, aliases: [String] = []) {
            self.status = status; self.command = command; self.cwd = cwd; self.path = path; self.aliases = aliases
        }
    }

    /// The OSC code the hook writes.
    public static let osc = 7502

    /// "status;command;cwd;path;aliases", every field but the status in base64.
    public static func parse(_ payload: String) -> Report? {
        let f = payload.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 4, let st = Int(f[0]) else { return nil }
        func d(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: t) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        let cmd = d(f[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return nil }
        let aliases = f.count > 4 ? d(f[4]).split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init) : []
        return Report(status: st, command: cmd, cwd: d(f[2]), path: d(f[3]), aliases: aliases)
    }

    /// What the command printed: the screen rows below the line it was typed
    /// on. The hook reports before the next prompt is drawn, so that is the end.
    public static func output(rows: [String], command: String) -> String {
        let first = command.split(separator: "\n").first.map(String.init) ?? command
        let key = String(first.prefix(40))
        // A terminal keeps the cells a tab skipped as NULs.
        let rows = rows.map { $0.replacingOccurrences(of: "\u{0}", with: " ") }
        let trimmed = rows.reversed().drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty }).reversed()
        let lines = Array(trimmed)
        if !key.isEmpty, let i = lines.lastIndex(where: { $0.contains(key) }) {
            return lines[(i + 1)...].joined(separator: "\n")
        }
        return lines.suffix(15).joined(separator: "\n")
    }

    /// Statuses that aren't mistakes: Ctrl-C, and a job stopped or suspended.
    public static let ignored: Set<Int> = [0, 130, 146, 148]

    /// The fix, or nil when no rule is sure enough.
    ///
    /// - commands: every program on PATH plus the shell's aliases and builtins.
    /// - dirs: the folders inside a folder (for cd).
    public static func suggest(_ r: Report, output: String, commands: Set<String>,
                               dirs: @escaping (String) -> [String] = { _ in [] }) -> String? {
        guard !ignored.contains(r.status) else { return nil }
        let cmd = r.command
        // Any program can write this report, and what it printed is anyone's
        // text, so a fix is only ever something you can read whole: no
        // control characters (a CR would press Return) and nothing hidden.
        guard isPlain(cmd) else { return nil }
        let toks = tokens(cmd)
        guard let prog = toks.first(where: { !isAssignment($0.text) && $0.text != "sudo" }) else { return nil }
        let rules: [() -> String?] = [
            { gitUpstream(output) },
            { similar(cmd, toks: toks, output: output) },
            { notFound(r, cmd: cmd, prog: prog, output: output, commands: commands) },
            { cdTypo(cmd, toks: toks, output: output, cwd: r.cwd, dirs: dirs) },
            { mkdirParents(cmd, prog: prog, output: output) },
            { notExecutable(cmd, prog: prog, output: output) },
            { needsSudo(cmd, prog: prog, output: output) },
        ]
        for rule in rules {
            if let s = rule(), s != cmd, isPlain(s) { return s }
        }
        return nil
    }

    /// Longer than this and the pill would show only part of it.
    static let longest = 200

    static func isPlain(_ s: String) -> Bool {
        s.count <= longest && s.unicodeScalars.allSatisfy {
            ![.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned].contains($0.properties.generalCategory)
        }
    }

    /// One command and its words: nothing that starts a second command,
    /// runs one inside, or writes to a file. For what a program printed.
    static func isOneCommand(_ s: String) -> Bool { !s.contains(where: { ";&|`$<>(){}\\\"'!*?#~".contains($0) }) }

    // MARK: - rules

    /// git push on a branch with no upstream prints the command to use.
    static func gitUpstream(_ out: String) -> String? {
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("git push --set-upstream ") || t.hasPrefix("git push -u ") { return isOneCommand(t) ? t : nil }
        }
        return nil
    }

    /// git, gh, npm, cargo, brew and friends name the command they think you meant.
    static func similar(_ cmd: String, toks: [Token], output out: String) -> String? {
        let lines = out.components(separatedBy: "\n")
        var candidate: String?
        for (i, line) in lines.enumerated() {
            let l = line.lowercased()
            let block = l.contains("the most similar command") || l.contains("did you mean this?")
                || l.contains("did you mean one of these?")
            if block {
                candidate = lines[(i + 1)...].map { $0.trimmingCharacters(in: .whitespaces.union(.controlCharacters)) }
                    .first(where: { !$0.isEmpty })
                break
            }
            if let m = inlineMeant(line) { candidate = m; break }
        }
        guard var c = candidate else { return nil }
        if let hash = c.range(of: " #") { c = String(c[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
        guard !c.isEmpty, isOneCommand(c) else { return nil }
        // A whole command (npm): use it as it stands.
        if let p = toks.first?.text, c.hasPrefix(p + " ") { return c }
        guard !c.contains(" ") else { return nil }
        // Otherwise one word, in place of the word the tool complained about:
        // the one it quoted, else the first after the program.
        let quoted = quotedWords(out)
        let bad = toks.dropFirst().first(where: { quoted.contains($0.text) })
            ?? toks.dropFirst().first(where: { !$0.text.hasPrefix("-") })
        guard let bad else { return nil }
        return replace(cmd, bad, with: c)
    }

    /// "Did you mean `x`?" on one line.
    static func inlineMeant(_ line: String) -> String? {
        guard let r = line.range(of: "did you mean", options: .caseInsensitive) else { return nil }
        var rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix(":") { rest = rest.dropFirst().trimmingCharacters(in: .whitespaces) }
        guard rest.hasSuffix("?"), rest.count > 1 else { return nil }
        rest.removeLast()
        let w = rest.trimmingCharacters(in: CharacterSet(charactersIn: "`'\"“”‘’ "))
        guard !w.isEmpty, !w.contains(" "), w.lowercased() != "this", w.lowercased() != "one" else { return nil }
        return w
    }

    /// A program that isn't there: the nearest one that is.
    static func notFound(_ r: Report, cmd: String, prog: Token, output: String, commands: Set<String>) -> String? {
        // The shell names the word it couldn't find; in `cd x && gti` that isn't the first.
        var word = prog
        if let named = notFoundName(output), let t = tokens(cmd).first(where: { $0.text == named }) { word = t }
        else if !(r.status == 127 && output.contains("command not found")) { return nil }
        guard !word.text.contains("/"), !commands.contains(word.text) else { return nil }
        guard let best = nearest(word.text, in: commands) else { return nil }
        return replace(cmd, word, with: best)
    }

    /// zsh: "command not found: gti"; bash: "gti: command not found".
    static func notFoundName(_ out: String) -> String? {
        for line in out.split(separator: "\n").map(String.init) {
            if let r = line.range(of: "command not found: ") {
                return line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            }
            if let r = line.range(of: ": command not found") {
                let head = line[..<r.lowerBound]
                return head.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        return nil
    }

    /// cd into a folder whose name is a letter or two off.
    static func cdTypo(_ cmd: String, toks: [Token], output: String, cwd: String, dirs: (String) -> [String]) -> String? {
        let l = output.lowercased()
        guard l.contains("no such file or directory") || l.contains("not a directory") else { return nil }
        // The last `cd x` in the line: on its own, or after && or ;.
        guard let i = toks.indices.last(where: { toks[$0].text == "cd" && $0 + 1 < toks.count }) else { return nil }
        let ends = ["&&", "||", ";", "|"]
        guard i == 0 || ends.contains(toks[i - 1].text) || toks[i - 1].text.hasSuffix(";") else { return nil }
        guard i + 2 == toks.count || ends.contains(toks[i + 2].text) else { return nil }
        let argTok = toks[i + 1]
        guard l.contains(argTok.text.lowercased()) else { return nil }
        let arg = argTok.text.hasSuffix("/") ? String(argTok.text.dropLast()) : argTok.text
        guard !arg.isEmpty else { return nil }
        let parent: String, name: String, lead: String
        if let slash = arg.lastIndex(of: "/") {
            lead = String(arg[...slash])
            name = String(arg[arg.index(after: slash)...])
            let p = String(arg[..<slash])
            let expanded = p.hasPrefix("~") ? NSString(string: p).expandingTildeInPath : p
            parent = expanded.hasPrefix("/") ? expanded : (cwd as NSString).appendingPathComponent(expanded)
        } else {
            lead = ""; name = arg; parent = cwd
        }
        guard !name.isEmpty, !parent.isEmpty else { return nil }
        let found = dirs(parent)
        let pick = found.first(where: { $0.lowercased() == name.lowercased() }) ?? nearest(name, in: Set(found))
        guard let pick else { return nil }
        return replace(cmd, argTok, with: quoteIfNeeded(lead + pick))
    }

    static func mkdirParents(_ cmd: String, prog: Token, output: String) -> String? {
        guard prog.text == "mkdir", output.contains("No such file or directory"),
              !cmd.contains(" -p") else { return nil }
        return replace(cmd, prog, with: "mkdir -p")
    }

    /// ./run.sh: permission denied — it was never made executable.
    static func notExecutable(_ cmd: String, prog: Token, output: String) -> String? {
        guard prog.text.contains("/"), output.lowercased().contains("permission denied: \(prog.text.lowercased())") else { return nil }
        return "chmod +x \(prog.text) && \(cmd)"
    }

    static let noSudo: Set<String> = ["git", "ssh", "scp", "cd", "gh", "rsync", "curl", "brew", "npm", "pip", "pip3"]

    static func needsSudo(_ cmd: String, prog: Token, output: String) -> String? {
        guard !cmd.hasPrefix("sudo "), !noSudo.contains(prog.text) else { return nil }
        // Only a single command: sudo in front of a chain covers just its first part.
        guard !["&&", "||", ";", "|"].contains(where: { cmd.contains($0) }) else { return nil }
        let l = output.lowercased()
        let says = ["permission denied", "eacces", "must be run as root", "requires root",
                    "are you root", "must be superuser", "need to be root"].contains { l.contains($0) }
        guard says, !l.contains("operation not permitted") else { return nil }
        return "sudo " + cmd
    }

    // MARK: - the nearest name

    /// Favoured when two names are as close as each other.
    public static let common = ["git", "ls", "cd", "cat", "grep", "python3", "pip3", "npm", "npx", "node", "brew",
                                "make", "swift", "claude", "codex", "open", "vim", "nano", "code", "docker", "ssh",
                                "curl", "mkdir", "rm", "cp", "mv", "echo", "less", "head", "tail", "find", "gh",
                                "cargo", "go", "yarn", "pnpm", "tmux", "man", "which", "sudo", "kill", "ps", "top",
                                "clear", "exit", "history", "touch", "chmod", "tar", "unzip", "diff", "sed", "awk",
                                "python", "pip", "ruby", "bun", "deno", "rg", "fd", "bat", "jq", "wget", "source"]

    public static let builtins: Set<String> = ["cd", "echo", "export", "source", "alias", "exit", "history", "pushd",
                                               "popd", "type", "which", "unset", "jobs", "fg", "bg", "kill", "print",
                                               "printf", "read", "set", "eval", "exec", "time", "dirs", "rehash",
                                               "unalias", "setopt", "unsetopt", "where", "whence", "bindkey"]

    static func nearest(_ word: String, in names: Set<String>) -> String? {
        let n = word.count
        guard n >= 2 else { return nil }
        let limit = n <= 4 ? 1 : (n <= 8 ? 2 : 3)
        let lw = word.lowercased()
        var best: (d: Int, rank: Int, first: Int, len: Int, name: String)?
        for name in names where abs(name.count - n) <= limit && name != word {
            let d = distance(lw, name.lowercased())
            guard d <= limit else { continue }
            let key = (d, common.firstIndex(of: name) ?? common.count,
                       name.first == word.first ? 0 : 1, abs(name.count - n), name)
            if best == nil || key < best! { best = key }
        }
        return best?.name
    }

    /// Edits between two words, a swap of neighbours counting as one.
    public static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[x.count][y.count]
    }

    /// Every program on a PATH, by name.
    public static func programs(path: String, fm: FileManager = .default) -> Set<String> {
        var out = Set<String>()
        for dir in path.split(separator: ":") where !dir.isEmpty {
            guard let names = try? fm.contentsOfDirectory(atPath: String(dir)) else { continue }
            for n in names where !n.hasPrefix(".") { out.insert(n) }
        }
        return out
    }

    // MARK: - words

    struct Token { let text: String; let range: Range<String.Index> }

    static func tokens(_ s: String) -> [Token] {
        var out: [Token] = []
        var i = s.startIndex
        while i < s.endIndex {
            while i < s.endIndex, s[i] == " " || s[i] == "\t" { i = s.index(after: i) }
            guard i < s.endIndex else { break }
            let start = i
            while i < s.endIndex, s[i] != " ", s[i] != "\t" { i = s.index(after: i) }
            out.append(Token(text: String(s[start..<i]), range: start..<i))
        }
        return out
    }

    static func isAssignment(_ t: String) -> Bool {
        guard let eq = t.firstIndex(of: "="), eq != t.startIndex else { return false }
        return t[..<eq].allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    static func replace(_ s: String, _ t: Token, with new: String) -> String {
        s.replacingCharacters(in: t.range, with: new)
    }

    static func quotedWords(_ s: String) -> Set<String> {
        var out = Set<String>()
        for q in ["'", "\"", "`"] {
            let parts = s.components(separatedBy: q)
            var i = 1
            while i < parts.count { out.insert(parts[i]); i += 2 }
        }
        return out
    }

    static func quoteIfNeeded(_ s: String) -> String {
        s.contains(" ") ? "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" : s
    }

    // MARK: - the hook

    /// A desk whose command replaces its shell with a fresh zsh (the plain
    /// shell desk's `exec zsh -l`) would start that zsh without the hook,
    /// since the first one handed ZDOTDIR back. Plain `exec zsh -l` is the
    /// shell the pane already runs, so nil: nothing to type but the cd. Any
    /// other start of zsh is given the hook.
    public static func keepingHook(_ command: String, dir: String, original: String?, loginIsZsh: Bool) -> String? {
        let t = command.trimmingCharacters(in: .whitespaces)
        let words = t.split(separator: " ", maxSplits: 2).map(String.init)
        guard words.count >= 2, words[0] == "exec" else { return command }
        let zsh = ["zsh", "/bin/zsh", "/usr/bin/zsh", "/opt/homebrew/bin/zsh"].contains(words[1])
            || (loginIsZsh && ["$SHELL", "${SHELL}"].contains(words[1]))
        guard zsh else { return command }
        if words.count == 2 || words[2] == "-l" || words[2] == "--login" { return nil }
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var env = "ZDOTDIR=" + q(dir)
        if let o = original { env += " COLDFALL_ZDOTDIR_ORIG=" + q(o) }
        return "exec env " + env + " " + t.dropFirst(5)
    }

    /// Coldfall's shells start with ZDOTDIR pointing at a folder holding only
    /// this. It puts ZDOTDIR back as it was, reads your own .zshenv, and adds
    /// two hooks; zsh then reads your .zprofile, .zshrc and .zlogin from your
    /// own folder as always. The hooks write OSC 7502 after a command fails
    /// (not after Ctrl-C), and nothing at all after one that worked.
    public static let zshenv = #"""
    # Coldfall: say when a command fails, so Coldfall can offer a fix.
    # Made by Coldfall; rewritten when it starts. Turn it off in Settings.
    if [[ -n "${COLDFALL_ZDOTDIR_ORIG+x}" ]]; then
      export ZDOTDIR="$COLDFALL_ZDOTDIR_ORIG"
      unset COLDFALL_ZDOTDIR_ORIG
    else
      unset ZDOTDIR
    fi
    [[ -f "${ZDOTDIR:-$HOME}/.zshenv" ]] && source "${ZDOTDIR:-$HOME}/.zshenv"
    if [[ -o interactive ]]; then
      _coldfall_cmd=
      _coldfall_preexec() { _coldfall_cmd="$1" }
      _coldfall_precmd() {
        local st=$?
        [[ -n "$_coldfall_cmd" ]] || return 0
        local c="$_coldfall_cmd"
        _coldfall_cmd=
        (( st == 0 || st == 130 || st == 146 || st == 148 )) && return 0
        printf '\e]7502;%s;%s;%s;%s;%s\a' "$st" \
          "$(print -rn -- "$c" | /usr/bin/base64)" \
          "$(print -rn -- "$PWD" | /usr/bin/base64)" \
          "$(print -rn -- "$PATH" | /usr/bin/base64)" \
          "$(print -rn -- "${(k)aliases}" | /usr/bin/base64)"
        return 0
      }
      autoload -Uz add-zsh-hook
      add-zsh-hook preexec _coldfall_preexec
      precmd_functions=(_coldfall_precmd $precmd_functions)
    fi
    """# + "\n"
}
