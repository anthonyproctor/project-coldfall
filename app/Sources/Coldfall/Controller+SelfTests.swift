// Trying the running app from the command line, in a throwaway home.

import AppKit
import SwiftTerm
import ColdfallCore

extension Controller {
    /// The live flags: `--split`, `--beside` and the self-tests.
    func runSelfTests() {
        // `--split` outside a snapshot: a shell split in the startup desk
        // once it is up. For trying a split without a click.
        if !CommandLine.arguments.contains("--snapshot"), CommandLine.arguments.contains("--split") {
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                guard self.visible?.started == true else { return }
                t.invalidate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.splitRight() }
            }
        }
        // `--beside <desk>` outside a snapshot: open that desk next to the
        // startup one once it is up. For trying two desks without a click.
        if !CommandLine.arguments.contains("--snapshot"),
           let b = CommandLine.arguments.firstIndex(of: "--beside"), b + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[b + 1].split(separator: ",").map(String.init)
            // Once a desk is on screen to be beside (the launch screen waits
            // on Start first); given up on after half a minute.
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                // The launch screen waits on Start: press it.
                guard self.visible?.started == true else { if tries == 2 { self.startWaiting() }; return }
                t.invalidate()
                for name in names { if let i = self.deskIndex(name) { self.openBeside(i) } }
            }
        }
        // `--tabs-selftest a,b`: once a desk is up, start those beside it and
        // move the tabs about by real drags (to the front, into a group, out
        // of it), printing the row after each step. For a throwaway home; it
        // quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--tabs-selftest"), g + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[g + 1].split(separator: ",").map(String.init)
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                guard self.visible?.started == true else { if tries == 2 { self.startWaiting() }; return }
                t.invalidate()
                for name in names { if let i = self.deskIndex(name) { self.openBeside(i) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.tabsSelfTest() }
            }
        }
        // `--wrap-selftest a,b`: start those desks, wrap each up as the button
        // does, print how each goes, then open the first again and press Start
        // Fresh. For a throwaway home with stand-in agents; it quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--wrap-selftest"), g + 1 < CommandLine.arguments.count {
            wrapSelfTest(CommandLine.arguments[g + 1].split(separator: ",").map(String.init))
        }
        // `--newagent-selftest <file>`: look once, put that agent file in the
        // first desk's folder, look again, add its desk. Throwaway homes only.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--newagent-selftest"), g + 1 < CommandLine.arguments.count, let dir = desks.first?.resolvedCwd {
            let file = CommandLine.arguments[g + 1]
            var n = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                n += 1
                func say(_ s: String) { print("\(s): cards \(self.newAgentCards().map(\.desk)), known \(self.ui.agentsKnown.values.map(\.count)), desks \(self.desks.map(\.name)), shown \(self.visible?.desk.name ?? "-")"); fflush(stdout) }
                if n == 2 { self.checkNewAgents() }
                if n == 4 {
                    say("first look")
                    let to = dir + "/.claude/agents/" + (file as NSString).lastPathComponent
                    try? FileManager.default.copyItem(atPath: file, toPath: to)
                    try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: to)
                    self.checkNewAgents()
                }
                if n == 6 { say("file added"); if let a = self.newAgents.first { self.settleNewAgent(a, add: true) } }
                if n == 8 { say("desk added"); self.checkNewAgents() }
                if n == 10 { say("looked again"); exit(0) }
            }
        }
        // `--assistant-selftest "question"`: open the panel, ask that, and print
        // each change, then check that closing the panel while
        // Coldfall is hidden leaves it running. For a throwaway home with a stand-in `claude` on PATH.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--assistant-selftest"), g + 1 < CommandLine.arguments.count {
            let q = CommandLine.arguments[g + 1]
            var last = "", n = 0
            Timer.inEveryMode(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self else { return }
                n += 1
                if n == 1 { print("shortcut given: \(self.askKey.set(GlobalKey.choices[1]) { [weak self] in self?.ask.toggle() })") }
                // Asked from another app: Coldfall must not come forward for it.
                if n == 6 { NSApp.hide(nil) }
                if n == 8 { self.ask.open() }
                if n == 12 { self.ask.test(q) }
                if n == 48 { self.ask.test("and again") }
                if n == 76 { self.ask.close() }
                let now = "\(self.ask.state), yeti \(self.drip.view.mood) listening \(self.drip.view.listening), front app \(NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() ? "Coldfall" : "another"), hidden \(NSApp.isHidden)"
                if now != last { last = now; print("[\(Double(n) / 4)s] \(now)"); fflush(stdout) }
                if n == 88 { self.ask.end(); print("still here after closing it hidden: \(self.ask.state)"); exit(0) }
            }
        }
        // `--drip-selftest a,b`: start those desks, point at Drip without
        // moving the real pointer, answer the first question on its card,
        // move away, and print each step. For a throwaway home with stand-in
        // agents, on a Mac with a notch; it quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--drip-selftest"), g + 1 < CommandLine.arguments.count {
            dripSelfTest(CommandLine.arguments[g + 1].split(separator: ",").map(String.init))
        }
        // `--grid-selftest a,b,c`: once a desk is up, put those beside it and
        // walk the grid (go to one, replace one, change places, take one
        // off), printing what is on screen after each step. For a throwaway
        // home; it quits when done.
        if !CommandLine.arguments.contains("--snapshot"),
           let g = CommandLine.arguments.firstIndex(of: "--grid-selftest"), g + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[g + 1].split(separator: ",").map(String.init)
            var tries = 0
            Timer.inEveryMode(withTimeInterval: 1, repeats: true) { [weak self] t in
                tries += 1
                guard let self, tries < 30 else { t.invalidate(); return }
                // The launch screen waits on Start: press it.
                guard self.visible?.started == true else { if tries == 2 { self.startWaiting() }; return }
                t.invalidate()
                self.gridSelfTest(names)
            }
        }
    }
}
