import Foundation

/// A desk asking for a decision: `coldfall-cli decide --from <desk> "question" --option …`.
///
/// A notice (see Notice) tells you something. A decision asks: one question,
/// the facts behind it, two to four answers, and the one the desk would pick.
/// It shows in Needs You with the answers as buttons, and the one pressed is
/// typed into the desk as your message.
///
/// An answer is for the question as it was asked. A desk has one decision up
/// at a time; asking again, with anything changed, is a new one with a new id,
/// and a press meant for the old one does nothing. What is typed says so too:
/// it names the question and tells the desk to ask again if it has changed.
///
/// An option's `confirm` is for what can't be taken back (a message sent,
/// money moved): exactly what will happen, shown in full before a second
/// press. It is refused when too long rather than cut, since approving a cut
/// version is approving something nobody has read.
public enum Decision {
    public static func newId() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    public struct Option: Codable, Equatable {
        public var label: String
        /// Why, or what follows from it. A few words.
        public var why: String?
        /// Exactly what will be sent or paid if this one is chosen.
        public var confirm: String?
        public init(label: String, why: String? = nil, confirm: String? = nil) { self.label = label; self.why = why; self.confirm = confirm }
    }

    public struct Item: Codable, Equatable {
        public var id: String
        public var desk: String
        public var question: String
        public var facts: [String]
        public var options: [Option]
        /// The recommended one, by its place.
        public var best: Int?
        public var time: Double
        /// Set when it asks to keep a correction (KeptRules). It has its own
        /// place beside the desk's other question.
        public var keep: KeptRules.Rule?
        public init(id: String = newId(), desk: String, question: String, facts: [String] = [],
                    options: [Option], best: Int? = nil, time: Double = Date().timeIntervalSince1970) {
            self.id = id; self.desk = desk; self.question = question; self.facts = facts
            self.options = options; self.best = best; self.time = time
        }
        /// The recommended answer first, the rest as given: places in `options`.
        public var order: [Int] { best.map { b in [b] + options.indices.filter { $0 != b } } ?? Array(options.indices) }
    }

    public static let maxQuestion = 200, maxFacts = 4, maxFact = 200, maxLabel = 48, maxWhy = 100, maxConfirm = 1500
    public static let ttl: TimeInterval = 7 * 86400
    public static let usage = """
        usage: coldfall-cli decide --from <your desk> "the question?"
                 --option "answer :: why, in a few words"   two to four of these
                   --confirm "exactly what will be sent or paid"   right after an option that can't be taken back
                 --best "answer"                            the one you'd pick
                 --fact "what it rests on"                  up to four
               coldfall-cli decide --from <your desk> --clear | --list
        """

    public enum Parsed: Equatable { case ask(Item), clear(String), list, wrong(String) }

    /// The command's words, after `decide`.
    public static func parse(_ args: [String], now: Date = Date()) -> Parsed {
        var from: String?, words: [String] = [], facts: [String] = [], options: [Option] = [], best: String?
        var clear = false, i = 0
        func line(_ s: String) -> String { Notice.clean(s, max: .max) }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--list": return .list
            case "--clear": clear = true
            case "--from", "--fact", "--option", "--best", "--confirm":
                guard i + 1 < args.count else { return .wrong("\(a) needs something after it.") }
                i += 1
                let v = args[i]
                switch a {
                case "--from": from = v
                case "--fact": facts.append(line(v))
                case "--best": best = line(v)
                case "--confirm":
                    guard !options.isEmpty else { return .wrong("--confirm goes right after the option it's about.") }
                    options[options.count - 1].confirm = paragraphs(v)
                default:
                    let p = v.components(separatedBy: "::")
                    let why = p.count > 1 ? line(p.dropFirst().joined(separator: "::")) : ""
                    options.append(Option(label: line(p[0]), why: why.isEmpty ? nil : why))
                }
            default:
                if a.hasPrefix("--") { return .wrong("There's no \(a).") }
                words.append(a)
            }
            i += 1
        }
        guard let desk = from, !desk.isEmpty else { return .wrong("Say which desk is asking, with --from.") }
        if clear { return .clear(desk) }
        let place = best.flatMap { b in options.firstIndex { $0.label.lowercased() == b.lowercased() } }
        if let b = best, place == nil { return .wrong("--best \"\(b)\" isn't one of the options.") }
        let it = Item(desk: desk, question: line(words.joined(separator: " ")), facts: facts, options: options,
                      best: place, time: now.timeIntervalSince1970)
        return problem(it).map(Parsed.wrong) ?? .ask(it)
    }

    /// Control characters out, line breaks kept: what will be sent is shown as it is.
    static func paragraphs(_ s: String) -> String {
        s.components(separatedBy: .newlines).map { Notice.clean($0, max: .max) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why it can't be asked, in words for the agent, or nil.
    public static func problem(_ d: Item) -> String? {
        if d.question.isEmpty { return "It has no question." }
        if d.question.count > maxQuestion { return "Keep the question to \(maxQuestion) characters; the rest belongs in --fact." }
        if d.facts.count > maxFacts { return "Keep it to \(maxFacts) facts." }
        if d.facts.contains(where: { $0.isEmpty || $0.count > maxFact }) { return "Each fact is one line of up to \(maxFact) characters." }
        if !(2...4).contains(d.options.count) { return "Give two to four options." }
        if d.options.contains(where: { $0.label.isEmpty || $0.label.count > maxLabel }) { return "An option's answer is up to \(maxLabel) characters; put why after \" :: \"." }
        if d.options.contains(where: { ($0.why?.count ?? 0) > maxWhy }) { return "Keep an option's why to \(maxWhy) characters." }
        if Set(d.options.map { $0.label.lowercased() }).count != d.options.count { return "Two options say the same thing." }
        if let b = d.best, !d.options.indices.contains(b) { return "The recommended option isn't there." }
        for c in d.options.compactMap(\.confirm) {
            if c.isEmpty { return "--confirm says exactly what will be sent or paid." }
            if c.count > maxConfirm { return "--confirm is over \(maxConfirm) characters. It has to be shown whole, so ask about a shorter one, or in the desk." }
        }
        return nil
    }

    /// What is typed into the desk for this answer.
    public static func message(_ d: Item, _ option: Int) -> String? {
        guard d.options.indices.contains(option) else { return nil }
        if d.keep != nil { return KeptRules.message(d, option) }
        var m = "My answer to \"\(d.question)\": \(d.options[option].label)."
        if d.options[option].confirm != nil { m += " I read exactly what you showed me with it, and this covers only that." }
        return m + " If anything about it has changed since you asked, ask me again first. (decision \(d.id))"
    }

    // MARK: - the ones up

    public static var path: String { (RemoteOpen.root as NSString).appendingPathComponent("decisions.json") }
    private static let lock = NSLock()

    /// Oldest first.
    public static func all(now: Date = Date()) -> [Item] {
        lock.lock(); defer { lock.unlock() }
        return load(now)
    }

    private static func load(_ now: Date) -> [Item] {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), let n = a[.size] as? Int, n < 1 << 20,
              let d = FileManager.default.contents(atPath: path) else { return [] }
        return ((try? JSONDecoder().decode([Item].self, from: d)) ?? [])
            .filter { now.timeIntervalSince1970 - $0.time < ttl && problem($0) == nil }.sorted { $0.time < $1.time }
    }

    private static func save(_ items: [Item]) {
        Secret.folder(RemoteOpen.root)
        if let d = try? JSONEncoder().encode(items) { _ = Secret.write(d, to: path) }
    }

    /// Put one up, in place of the desk's last.
    public static func add(_ d: Item, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        save(load(now).filter { $0.desk != d.desk || ($0.keep == nil) != (d.keep == nil) } + [d])
    }

    /// Take down a desk's own question (`all`: a rule to keep too), or only
    /// the one with this id. False when there was none.
    @discardableResult
    public static func clear(desk: String, id: String? = nil, all: Bool = false, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let items = load(now), rest = items.filter { $0.desk != desk || (id != nil ? $0.id != id : !all && $0.keep != nil) }
        guard rest.count != items.count else { return false }
        save(rest)
        return true
    }

    public static func rename(from old: String, to new: String, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        var items = load(now)
        guard items.contains(where: { $0.desk == old }) else { return }
        for i in items.indices where items[i].desk == old { items[i].desk = new }
        save(items)
    }
}
