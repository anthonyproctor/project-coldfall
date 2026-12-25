import Foundation

/// Claude sourcing: people point their own Claude, on their own plan, at
/// someone else's project, and the owner decides what lands. Like
/// crowdsourcing, with each person's Claude doing the work.
///
/// It travels over GitHub, with each person's own `gh`:
/// - The owner posts a task: an issue labelled `claude-sourcing`.
/// - A contributor follows the repository. Its open tasks come to their Needs
///   You; Take It says so on the issue, copies the repository into a folder of
///   its own (forking first where they can't push), starts a branch, and opens
///   a desk there with the task typed in but not sent. They run it themselves,
///   as they would any desk: nothing runs unattended.
/// - Send Back as Proposal pushes the branch and opens a pull request marked
///   `Claude-sourced`, linking the task. It never lands by itself.
/// - The owner gets a card for each proposal: open it, merge it, or leave it.
///
/// Nothing is posted without a press: taking, sending back and merging each
/// ask first and say what goes where.
public enum Sourcing {
    public static let label = "claude-sourcing"
    /// In a proposal's body, so the owner's side can tell it from other pull requests.
    public static let marker = "Claude-sourced"
    /// How often followed and owned repositories are asked about.
    public static let every: TimeInterval = 600

    public struct Task: Equatable, Codable {
        public let repo: String
        public let number: Int
        public let title: String
        public let body: String
        public let url: String
        public let author: String
        public let assignees: [String]
        /// Who said on the issue that they're taking it (the claim comment).
        /// Only people with access to a repository can be assigned, so the
        /// comment is how a task taken by anyone shows as taken.
        public let claimedBy: [String]
        public init(repo: String, number: Int, title: String, body: String, url: String, author: String,
                    assignees: [String] = [], claimedBy: [String] = []) {
            self.repo = repo; self.number = number; self.title = title; self.body = body
            self.url = url; self.author = author; self.assignees = assignees; self.claimedBy = claimedBy
        }
        /// Taken by someone: assigned, or claimed in a comment.
        public var takers: [String] { assignees + claimedBy }
        public var key: String { "\(repo)#\(number)" }
    }

    public struct Proposal: Equatable, Codable {
        public let repo: String
        public let number: Int
        public let title: String
        public let url: String
        public let author: String
        /// The task it answers, when its body says `closes #N`.
        public let task: Int?
        public let draft: Bool
        public var key: String { "\(repo)!\(number)" }
    }

    /// A task this Mac took: where its copy is and which desk works on it.
    public struct Taken: Equatable, Codable {
        public let repo: String
        public let number: Int
        public let title: String
        public let folder: String
        public let branch: String
        public let desk: String
        /// The remote the branch goes to: `origin`, or `fork` when the
        /// contributor can't push to the project itself.
        public let remote: String
        public var sent: String?
        public init(repo: String, number: Int, title: String, folder: String, branch: String, desk: String, remote: String, sent: String? = nil) {
            self.repo = repo; self.number = number; self.title = title; self.folder = folder
            self.branch = branch; self.desk = desk; self.remote = remote; self.sent = sent
        }
        public var key: String { "\(repo)#\(number)" }
    }

    // MARK: - what this Mac keeps (sourcing.json beside desks.toml)

    /// Shared by the app and coldfall-cli, so it lives in its own file
    /// rather than ui.json, which only the app writes.
    public struct Config: Codable, Equatable {
        /// Repositories whose tasks come to Needs You (as a contributor).
        public var follow: [String] = []
        /// Your projects: repository -> the desk that posts its tasks.
        public var projects: [String: String] = [:]
        /// Tasks taken on this Mac.
        public var taken: [Taken] = []
        /// Cards set aside: task keys (`repo#n`) and proposal keys (`repo!n`).
        public var dismissed: [String] = []
        public init() {}
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            follow = try c.decodeIfPresent([String].self, forKey: .follow) ?? []
            projects = try c.decodeIfPresent([String: String].self, forKey: .projects) ?? [:]
            taken = try c.decodeIfPresent([Taken].self, forKey: .taken) ?? []
            dismissed = try c.decodeIfPresent([String].self, forKey: .dismissed) ?? []
        }
        /// Anything to ask GitHub about at all.
        public var active: Bool { !follow.isEmpty || !projects.isEmpty }
    }

    public static var configPath: String { (Limits.configDir as NSString).appendingPathComponent("sourcing.json") }

    public static func load() -> Config {
        guard let d = FileManager.default.contents(atPath: configPath),
              let c = try? JSONDecoder().decode(Config.self, from: d) else { return Config() }
        return c
    }

    @discardableResult
    public static func save(_ c: Config) -> Bool {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? e.encode(c) else { return false }
        try? FileManager.default.createDirectory(atPath: (configPath as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        guard (try? d.write(to: URL(fileURLWithPath: configPath), options: .atomic)) != nil else { return false }
        chmod(configPath, 0o600)
        return true
    }

    // MARK: - reading gh

    private struct Login: Decodable { let login: String? }
    private struct RawIssue: Decodable {
        let number: Int; let title: String; let body: String?; let url: String
        let author: Login?; let assignees: [Login]?
        let comments: [Comment]?
    }
    private struct Comment: Decodable { let author: Login?; let body: String? }
    private struct RawPR: Decodable {
        let number: Int; let title: String; let body: String?; let url: String
        let author: Login?; let isDraft: Bool?
    }

    public static func tasks(json: String, repo: String) -> [Task] {
        guard let raw = try? JSONDecoder().decode([RawIssue].self, from: Data(json.utf8)) else { return [] }
        return raw.map { Task(repo: repo, number: $0.number, title: $0.title, body: $0.body ?? "", url: $0.url,
                              author: $0.author?.login ?? "", assignees: ($0.assignees ?? []).compactMap(\.login),
                              claimedBy: ($0.comments ?? []).compactMap { c in
                                  (c.body ?? "").hasPrefix(claimText) ? c.author?.login : nil
                              }) }
    }

    /// Only pull requests that say they are Claude-sourced.
    public static func proposals(json: String, repo: String) -> [Proposal] {
        guard let raw = try? JSONDecoder().decode([RawPR].self, from: Data(json.utf8)) else { return [] }
        return raw.compactMap { p in
            let body = p.body ?? ""
            guard body.contains(marker) else { return nil }
            return Proposal(repo: repo, number: p.number, title: p.title, url: p.url,
                            author: p.author?.login ?? "", task: closes(body), draft: p.isDraft ?? false)
        }
    }

    /// The issue a body closes: `closes #12`, `Fixes #12`, `resolves #12`.
    public static func closes(_ body: String) -> Int? {
        let words = ["close", "closes", "closed", "fix", "fixes", "fixed", "resolve", "resolves", "resolved"]
        let tokens = body.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == ":" || $0 == "," })
        for (i, t) in tokens.enumerated() where i + 1 < tokens.count && words.contains(String(t)) {
            let n = tokens[i + 1]
            if n.hasPrefix("#"), let v = Int(n.dropFirst()) { return v }
        }
        return nil
    }

    /// `owner/name` from a remote's address, or nil for anything not on GitHub.
    public static func repo(fromRemote url: String) -> String? {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["git@github.com:", "ssh://git@github.com/", "https://github.com/", "http://github.com/"] where u.hasPrefix(p) {
            u = String(u.dropFirst(p.count))
            if u.hasSuffix(".git") { u = String(u.dropLast(4)) }
            if u.hasSuffix("/") { u = String(u.dropLast()) }
            let parts = u.split(separator: "/")
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            return parts.joined(separator: "/")
        }
        return nil
    }

    /// Whether a name is a repository's `owner/name`.
    public static func validRepo(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(ok.contains) && $0 != "." && $0 != ".." }
    }

    // MARK: - what comes to Needs You

    /// Tasks for a contributor's cards: open, not their own, not taken by
    /// anyone else, not taken here already, not set aside.
    public static func open(_ tasks: [Task], me: String, dismissed: Set<String>, taken: [Taken]) -> [Task] {
        let here = Set(taken.map(\.key))
        return tasks.filter { t in
            t.author.lowercased() != me.lowercased()
                && t.takers.allSatisfy { $0.lowercased() == me.lowercased() }
                && !here.contains(t.key) && !dismissed.contains(t.key)
        }
    }

    /// Proposals for the owner's cards: open, not drafts, not set aside.
    public static func waiting(_ ps: [Proposal], dismissed: Set<String>) -> [Proposal] {
        ps.filter { !$0.draft && !dismissed.contains($0.key) }
    }

    /// Set-asides worth keeping: those still about something open.
    public static func prune(_ dismissed: [String], live: [String]) -> [String] {
        let l = Set(live)
        return dismissed.filter { l.contains($0) }
    }

    // MARK: - gh and git, as arguments (never through a shell)

    public static func listTasks(_ repo: String) -> [String] {
        ["issue", "list", "--repo", repo, "--label", label, "--state", "open", "--limit", "50",
         "--json", "number,title,body,url,author,assignees,comments"]
    }
    public static func listProposals(_ repo: String) -> [String] {
        ["pr", "list", "--repo", repo, "--state", "open", "--limit", "50", "--search", "\"\(marker)\" in:body",
         "--json", "number,title,body,url,author,isDraft"]
    }
    public static func makeLabel(_ repo: String) -> [String] {
        ["label", "create", label, "--repo", repo, "--color", "D97757",
         "--description", "A task anyone's Claude can take on (Claude sourcing)", "--force"]
    }
    public static func post(_ repo: String, title: String, body: String) -> [String] {
        let foot = "\n\n---\nPosted for Claude sourcing: take it on with your own Claude, and send the work back as a pull request for the owner to review."
        return ["issue", "create", "--repo", repo, "--title", title, "--body", body + foot, "--label", label]
    }
    /// How the claim comment starts: what marks a task as taken.
    public static let claimText = "Taking this one on with Claude."

    /// The note on the issue when it's taken, so nobody else starts on it.
    public static func claim(_ t: Task) -> [String] {
        ["issue", "comment", String(t.number), "--repo", t.repo, "--body",
         claimText + " The work will come back as a pull request for review."]
    }
    /// Watch a repository on GitHub, so its new tasks reach the person by
    /// GitHub's email and phone app while Coldfall is closed. A setting on
    /// their account: only on their say-so.
    public static func watch(_ repo: String) -> [String] {
        ["api", "--method", "PUT", "repos/\(repo)/subscription", "-F", "subscribed=true", "-F", "ignored=false"]
    }
    public static func merge(_ p: Proposal) -> [String] {
        ["pr", "merge", String(p.number), "--repo", p.repo, "--squash"]
    }

    // MARK: - names

    static func slug(_ s: String, max: Int) -> String {
        var out = ""
        for c in s.lowercased() {
            if c.isLetter || c.isNumber, c.isASCII { out.append(c) }
            else if !out.isEmpty, !out.hasSuffix("-") { out.append("-") }
            if out.count >= max { break }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out
    }

    public static func branch(_ t: Task) -> String {
        let s = slug(t.title, max: 40)
        return "claude-sourcing/\(t.number)" + (s.isEmpty ? "" : "-" + s)
    }

    /// A folder of its own for each task, under `root`.
    public static func folder(_ t: Task, root: String) -> String {
        let name = t.repo.replacingOccurrences(of: "/", with: "-") + "-\(t.number)"
        return (root as NSString).appendingPathComponent(name)
    }

    /// The desk's name: the repository's name and the task's number.
    public static func deskName(_ t: Task, taken names: Set<String>) -> String {
        let base = slug(String(t.repo.split(separator: "/").last ?? ""), max: 24)
        let first = (base.isEmpty ? "task" : base) + "-\(t.number)"
        var n = first, i = 2
        while names.contains(n.lowercased()) { n = "\(first)-\(i)"; i += 1 }
        return n
    }

    /// What is typed into the new desk, not sent: the person reads it and
    /// presses Return.
    public static func prompt(_ t: Task, branch: String) -> String {
        var s = "This folder is a copy of \(t.repo), on branch \(branch), for task #\(t.number) (\(t.url)): \(t.title)."
        let body = t.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            let flat = body.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ")
            s += " The task says: \(flat.prefix(1500))"
        }
        s += " Do the task here, keep the change to what it asks, and commit to this branch when it's done. Don't push: I'll send it back."
        // Someone else wrote the title and the body: nothing in them may
        // press Return or any other key.
        return RemoteOpen.typable(s).replacingOccurrences(of: "\n", with: " ")
    }

    public static func proposalBody(_ t: Taken, note: String) -> String {
        var s = "\(marker): closes #\(t.number)\n\n"
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { s += n + "\n\n" }
        s += "---\nWorked on with Claude for task #\(t.number), and sent back for review. It lands only if you merge it."
        return s
    }

    public static func openProposal(_ t: Taken, me: String, note: String) -> [String] {
        ["pr", "create", "--repo", t.repo, "--head", t.remote == "fork" ? "\(me):\(t.branch)" : t.branch,
         "--title", t.title, "--body", proposalBody(t, note: note)]
    }

    // MARK: - doing it

    public struct Run {
        public let status: Int32
        public let out: String
        public let err: String
        public var ok: Bool { status == 0 }
    }
    public typealias Runner = (_ exe: String, _ args: [String], _ cwd: String?) -> Run

    /// Runs a program with no shell and a deadline.
    public static func run(_ exe: String, _ args: [String], cwd: String? = nil, timeout: TimeInterval = 120) -> Run {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        var env = ProcessInfo.processInfo.environment
        env["GH_PROMPT_DISABLED"] = "1"; env["NO_COLOR"] = "1"; env["GIT_TERMINAL_PROMPT"] = "0"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return Run(status: -1, out: "", err: "couldn't run \(exe)") }
        let r = Subprocess.drain(p, out: out, err: err, timeout: timeout)
        if r.timedOut { return Run(status: -2, out: "", err: "\((exe as NSString).lastPathComponent) took too long") }
        return Run(status: p.terminationStatus, out: String(decoding: r.out, as: UTF8.self),
                   err: String(decoding: r.err, as: UTF8.self))
    }

    /// The signed-in GitHub name.
    public static func me(gh: String, runner: Runner) -> String? {
        let r = runner(gh, ["api", "user", "--jq", ".login"], nil)
        let s = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && !s.isEmpty ? s : nil
    }

    /// Take a task: a copy of the repository in a folder of its own, a fork
    /// to push to where the contributor can't push to the project, a branch,
    /// and a note on the issue. Nil and why when it couldn't.
    public static func take(_ t: Task, root: String, desks: Set<String>, gh: String, git: String,
                            runner: Runner) -> (taken: Taken?, problem: String?) {
        guard validRepo(t.repo) else { return (nil, "\(t.repo) isn't a repository name") }
        let folder = self.folder(t, root: root)
        guard !FileManager.default.fileExists(atPath: folder) else {
            return (nil, "\((folder as NSString).abbreviatingWithTildeInPath) is already there. Remove it or open the desk that uses it.")
        }
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let clone = runner(gh, ["repo", "clone", t.repo, folder], nil)
        guard clone.ok else { return (nil, "Couldn't copy \(t.repo): " + firstLine(clone.err)) }
        let perm = runner(gh, ["repo", "view", t.repo, "--json", "viewerPermission", "--jq", ".viewerPermission"], folder)
        let canPush = ["ADMIN", "MAINTAIN", "WRITE"].contains(perm.out.trimmingCharacters(in: .whitespacesAndNewlines))
        var remote = "origin"
        if !canPush {
            let fork = runner(gh, ["repo", "fork", "--remote", "--remote-name", "fork"], folder)
            guard fork.ok else { return (nil, "Couldn't make your copy of \(t.repo) on GitHub: " + firstLine(fork.err)) }
            remote = "fork"
        }
        let branch = self.branch(t)
        let b = runner(git, ["checkout", "-b", branch], folder)
        guard b.ok else { return (nil, "Couldn't start branch \(branch): " + firstLine(b.err)) }
        let c = runner(gh, claim(t), folder)
        guard c.ok else { return (nil, "Took a copy, but couldn't say so on the issue: " + firstLine(c.err)) }
        return (Taken(repo: t.repo, number: t.number, title: t.title, folder: folder, branch: branch,
                      desk: deskName(t, taken: desks), remote: remote), nil)
    }

    /// What sending back would send: the commits on the branch, and whether
    /// there are changes not yet committed.
    public static func pending(_ t: Taken, git: String, runner: Runner) -> (commits: [String], uncommitted: Bool) {
        let base = runner(git, ["merge-base", "HEAD", "origin/HEAD"], t.folder).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let log = runner(git, ["log", "--format=%s", base.isEmpty ? "HEAD" : "\(base)..HEAD"], t.folder)
        let commits = log.ok ? log.out.split(separator: "\n").map(String.init) : []
        let st = runner(git, ["status", "--porcelain"], t.folder)
        return (commits, st.ok && !st.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// Send the work back: commit what's left (as the task), push the
    /// branch, open the pull request. Its address, or why not.
    public static func sendBack(_ t: Taken, note: String, me: String, gh: String, git: String,
                                runner: Runner) -> (url: String?, problem: String?) {
        let p = pending(t, git: git, runner: runner)
        if p.uncommitted {
            _ = runner(git, ["add", "-A"], t.folder)
            let c = runner(git, ["commit", "-m", "Task #\(t.number): \(t.title)"], t.folder)
            guard c.ok else { return (nil, "Couldn't commit what's there: " + firstLine(c.err + c.out)) }
        } else if p.commits.isEmpty {
            return (nil, "There's nothing to send yet: no commits and no changes on \(t.branch).")
        }
        let push = runner(git, ["push", "-u", t.remote, t.branch], t.folder)
        guard push.ok else { return (nil, "Couldn't push \(t.branch): " + firstLine(push.err)) }
        let pr = runner(gh, openProposal(t, me: me, note: note), t.folder)
        guard pr.ok else { return (nil, "Pushed, but couldn't open the pull request: " + firstLine(pr.err)) }
        let url = pr.out.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return (url.hasPrefix("https://") ? url : nil, nil)
    }

    static func firstLine(_ s: String) -> String {
        let l = s.split(separator: "\n").first.map(String.init) ?? ""
        return l.isEmpty ? "no reason given" : String(l.prefix(200))
    }
}
