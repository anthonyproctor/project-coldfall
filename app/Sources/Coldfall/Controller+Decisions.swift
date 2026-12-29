// Desks asking for a decision (coldfall-cli decide): the cards, and what a press does.

import AppKit
import ColdfallCore

extension Controller {
    func decisionCards() -> [FeedPanel.Item] {
        Decision.all().compactMap { q in
            guard let d = desks.first(where: { $0.name == q.desk }), !d.hidden else { return nil }
            return FeedPanel.Item(desk: q.desk, runtime: d.runtime, icon: d.icon, reason: q.question, prompt: nil, tail: q.facts.joined(separator: "\n"),
                                  unread: "", noticeAt: q.time,
                                  decision: .init(item: q, state: decisionState[q.id] ?? .asking, note: decisionNotes[q.id]))
        }
    }

    /// A press on a decision's card. The card says what it is about by id, so
    /// one drawn before the desk asked something else does nothing.
    func decide(_ id: String, _ press: FeedPanel.DecisionPress) {
        defer { feed.refresh(force: true) }
        guard let q = Decision.all().first(where: { $0.id == id }) else { forgetDecision(id); return }
        decisionNotes[id] = nil
        switch press {
        case .pick(let n):
            guard q.options.indices.contains(n) else { return }
            if q.options[n].confirm != nil { decisionState[id] = .confirming(n) } else { sendDecision(q, n) }
        case .confirm:
            // Only the one whose text is on the card.
            if case .confirming(let n)? = decisionState[id] { sendDecision(q, n) }
        case .back:
            decisionWork.removeValue(forKey: id)?.cancel()
            decisionState[id] = nil
        case .dismiss:
            Decision.clear(desk: q.desk, id: id)
            forgetDecision(id); notifier.clear(id: "decision." + q.desk)
        }
    }

    /// Typed into the desk after a moment to take it back in.
    private func sendDecision(_ q: Decision.Item, _ n: Int) {
        guard case .sending? = decisionState[q.id] else {
            decisionState[q.id] = .sending(n)
            let w = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.decisionWork[q.id] = nil
                self.decisionState[q.id] = nil
                // Asked again meanwhile, or taken down: this answer is for neither.
                if q.keep != nil {
                    // Kept whether or not the desk can be told now: it gets it at its next start.
                    if Decision.all().contains(q), let text = Decision.message(q, n) {
                        if let why = KeptRules.settle(q, n, desks: self.desks) { self.decisionNotes[q.id] = "Not kept. " + why } else {
                            _ = self.inboxSend(q.desk, text: text)
                            Decision.clear(desk: q.desk, id: q.id)
                            self.forgetDecision(q.id)
                        }
                    }
                } else if Decision.all().contains(q), let text = Decision.message(q, n) {
                    let a = self.inboxSend(q.desk, text: text)
                    if a.outcome == .sent {
                        Decision.clear(desk: q.desk, id: q.id)
                        self.forgetDecision(q.id); self.notifier.clear(id: "decision." + q.desk)
                    } else { self.decisionNotes[q.id] = "Not sent. " + a.message }
                }
                self.feed.refresh(force: true)
            }
            decisionWork[q.id] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
            return
        }
    }

    private func forgetDecision(_ id: String) {
        decisionWork.removeValue(forKey: id)?.cancel()
        decisionState[id] = nil; decisionNotes[id] = nil
    }

    func serveDecide(_ r: RemoteOpen.Request) {
        guard RemoteOpen.claim(r) else { return }
        if let k = r.text.flatMap({ try? JSONDecoder().decode(Decision.Item.self, from: Data($0.utf8)) })?.keep,
           let d = desks.first(where: { $0.name == r.desk }), let why = KeptRules.refusal(k, desk: d, on: KeptRules.isOn(for: d)) {
            RemoteOpen.answer(r, .init(.empty, why)); return
        }
        let a = RemoteOpen.askDecision(r, names: desks.map(\.name), hidden: Set(desks.filter(\.hidden).map(\.name)))
        if a.outcome == .asked, ui.notifyDesks, let q = Decision.all().first(where: { $0.desk == r.desk && r.text?.contains($0.id) == true }), q.keep == nil {
            notifier.notice(id: "decision." + r.desk, title: "\(r.desk) needs a decision", body: q.question)
        }
        if a.outcome == .cleared { notifier.clear(id: "decision." + r.desk) }
        RemoteOpen.answer(r, a)
        feed.refresh(force: false)
    }
}
