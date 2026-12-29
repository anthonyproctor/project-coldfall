#!/usr/bin/env python3
"""Does a message sent from the phone reach a real agent, sent and not just typed?

  scripts/send-check.py [build folder]    # after `swift build -c release` in app/; under a minute

A throwaway Coldfall opens real Claude Code desks (a throwaway home, a made-up
key and a server that isn't there, so nothing is asked and nothing is spent).
Each gets one message through the phone page's own route, and Claude's own
record of what it was sent has to say the same. The other tests stop at the
bytes Coldfall types or at a made-up Mac: on 2026-12-29 those passed while
Claude Code left every typed line over 63 bytes in its box, unsent. Needs
`claude` installed; says so and exits 3 without it.
"""
import http.cookiejar, json, os, re, shutil, signal, subprocess, sys, tempfile, time, urllib.request

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."); built = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else root + "/app/.build/release")
claude = shutil.which("claude")
if not claude: print("SKIPPED: claude isn't installed here"); sys.exit(3)
port, words = 47231, "please check the totals again before you send that to anyone "
line = lambda n: (words * 20)[:n].strip().ljust(n, "x")
SEND = {"short": line(20), "edge": line(64), "usual": line(87), "wrapup": line(574), "lines": line(90) + "\n" + line(70)}

home = os.path.realpath(tempfile.mkdtemp(prefix="cfs.", dir="/tmp")); cfg = home + "/.config/coldfall"; key = "sk-ant-api03-" + "x" * 80
agent = {"HOME": home, "CFFIXED_USER_HOME": home, "ANTHROPIC_API_KEY": key, "ANTHROPIC_BASE_URL": "http://127.0.0.1:9",
         "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_AUTOUPDATER": "1", "PATH": home + "/bin:/usr/bin:/bin"}
env = {**agent, "USER": "demo", "SHELL": "/bin/zsh", "TERM": "xterm", "LANG": "en_US.UTF-8", "COLDFALL_UPDATE_URL": "http://127.0.0.1:9", "COLDFALL_INBOX_TEST_PORT": str(port)}
if os.environ.get("COLDFALL_TERMINAL"): env["COLDFALL_TERMINAL"] = os.environ["COLDFALL_TERMINAL"]
cli = lambda *a: subprocess.run([built + "/coldfall-cli", *a], env=env, capture_output=True, text=True, timeout=30)

def main():
    for d in [cfg, home + "/.claude", home + "/bin"] + [f"{home}/w/{n}" for n in SEND]: os.makedirs(d)
    open(cfg + "/desks.toml", "w").write("".join(f'[desk.{n}]\nruntime = "claude"\ncwd = "{home}/w/{n}"\nkeep_running = true\n\n' for n in SEND))
    os.symlink(os.path.realpath(claude), home + "/bin/claude")      # only Claude: no other vendor's CLI is found and asked for its quota
    json.dump({"inboxOn": True, "seenWelcome": True, "confirmStart": False}, open(cfg + "/ui.json", "w"))
    json.dump({"hasCompletedOnboarding": True, "theme": "dark", "customApiKeyResponses": {"approved": [key[-20:]], "rejected": []},
               "projects": {f"{home}/w/{n}": {"hasTrustDialogAccepted": True, "hasCompletedProjectOnboarding": True} for n in SEND}}, open(home + "/.claude.json", "w"))
    open(home + "/.zshenv", "w").write("".join(f"export {k}='{v}'\n" for k, v in agent.items()))
    app = subprocess.Popen([built + "/Coldfall"], env=env, cwd=home, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(60):
            time.sleep(.25)
            if '"coldfallRunning" : true' in cli("running").stdout: break
        else: return ["Coldfall didn't come up in 15 seconds"]
        for n in SEND:
            r = cli("open", n)
            if r.returncode: return [f"{n} didn't open: {r.stdout}{r.stderr}"]
        waiting = set(SEND)
        until = time.time() + 25
        while time.time() < until:
            time.sleep(.5)
            waiting = {n for n in waiting if "❯" not in cli("read", n).stdout}
            if not waiting: break
        else: return [f"{n}: Claude didn't show its prompt:\n{cli('read', n).stdout[-600:]}" for n in waiting]
        time.sleep(2)
        web = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())); url = f"http://127.0.0.1:{port}"
        web.open(f"{url}/?t=" + open(cfg + "/inbox-token").read().strip(), timeout=10).read()
        said = {}
        for n, text in SEND.items():
            q = urllib.request.Request(url + "/api/send", json.dumps({"desk": n, "text": text}).encode(), {"Content-Type": "application/json", "X-Coldfall": "1"})
            said[n] = json.load(web.open(q, timeout=20))
        time.sleep(4)
        try: got = [json.loads(l) for l in open(home + "/.claude/history.jsonl")]
        except FileNotFoundError: got = []
        bad = []
        for n, text in SEND.items():
            mine = [g["display"] for g in got if g["project"].endswith("/w/" + n)]; ok = mine == [text]
            print(("ok    " if ok else "FAIL  ") + f"{n}: {len(text)} characters, the phone was told {said[n].get('outcome')!r}, Claude was sent {len(mine)}")
            if not ok: bad.append(f"{n}: got {mine!r}; its screen ends:\n" + cli("read", n).stdout[-500:])
        return bad
    finally:
        app.send_signal(signal.SIGTERM)
        try: app.wait(10)
        except subprocess.TimeoutExpired: app.kill()
        # The held desks outlive their Coldfall: end them by pid, then look.
        # The pid listed is the desk's shell, which ignores a TERM; the holder is its parent.
        held = [subprocess.run(["ps", "-o", "ppid=", "-p", str(h["pid"])], capture_output=True, text=True).stdout.strip() for h in json.loads(cli("holders").stdout or "[]")]
        for p in held:
            if p and p != "1": os.kill(int(p), signal.SIGTERM)
        time.sleep(1.5)
        for p in held:
            if p and p != "1" and subprocess.run(["ps", "-p", p], capture_output=True).returncode == 0: print("still running from this check:", p)

try: bad = main()
finally:
    shutil.rmtree(home, ignore_errors=True)
print("\n".join(bad)); print("FAIL" if bad else "PASS"); sys.exit(bool(bad))
