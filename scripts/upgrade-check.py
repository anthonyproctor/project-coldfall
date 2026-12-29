#!/usr/bin/env python3
"""Start this Coldfall from settings several older versions wrote, as someone who skipped releases would.

  scripts/upgrade-check.py               # after `swift build -c release` in app/; under a minute

For each version in scripts/upgrade (made by upgrade-record.py): it opens and
stays open, lists the same desks with the same settings, opens one, and after
a quit every setting the old version wrote still says the same. Settings that
were dropped on purpose are named in DROPPED. It never touches a running Coldfall.
"""
import json, os, re, shutil, signal, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."); built = sys.argv[1] if len(sys.argv) > 1 else root + "/app/.build/release"
old = root + "/scripts/upgrade"
# Old settings that no longer exist, and why.
DROPPED = {}
# Not settings: what the app was doing, which a new run writes again.
STATE = {"runningDesks", "lastDesk"}

def check(tag):
    bad, home = [], tempfile.mkdtemp(prefix="cfup.", dir="/tmp"); cfg = home + "/.config/coldfall"
    env = {"PATH": "/usr/bin:/bin", "HOME": home, "CFFIXED_USER_HOME": home, "USER": "demo", "SHELL": "/bin/zsh", "TERM": "xterm", "COLDFALL_UPDATE_URL": "http://127.0.0.1:9"}
    cli = lambda *a: subprocess.run([built + "/coldfall-cli", *a], env=env, capture_output=True, text=True, timeout=30)
    p = None
    try:
        os.makedirs(cfg); os.makedirs(home + "/w/api"); os.makedirs(home + "/w/docs")
        read = lambda f: open(os.path.join(old, tag, f)).read().replace("@HOME@", home)
        for f in os.listdir(os.path.join(old, tag)):
            if f != "listed.json": open(os.path.join(cfg, f), "w").write(read(f))
        was, now = {d["name"]: d for d in json.loads(read("listed.json"))}, {d["name"]: d for d in json.loads(cli("desks").stdout)}
        if list(was) != list(now): bad.append(f"desks were {list(was)}, now {list(now)}")
        for n in set(was) & set(now):
            for k in ("runtime", "cwd", "group", "agent"):
                if was[n].get(k) != now[n].get(k): bad.append(f"{n}: {k} was {was[n].get(k)}, now {now[n].get(k)}")
            # How a vendor's own CLI is started may change; its model, and a
            # desk's own command, may not.
            model = (re.search(r"--model (\S+)", now[n].get("launch", "")) or [None, None])[1]
            if was[n].get("model") != model: bad.append(f"{n}: model was {was[n].get('model')}, now {model}")
            if n == "api" and was[n]["launch"] != now[n]["launch"]: bad.append(f"{n}: command was {was[n]['launch']}, now {now[n]['launch']}")
        p = subprocess.Popen([built + "/Coldfall"], env=env, cwd=home, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(60):
            time.sleep(.25)
            if '"coldfallRunning" : true' in cli("running").stdout: break
        else: bad.append("it didn't come up in 15 seconds")
        r = cli("open", "api"); time.sleep(3)
        if r.returncode: bad.append("a desk didn't open: " + r.stdout.strip())
        if p.poll() is not None: bad.append(f"it ended by itself ({p.returncode})")
        else: p.send_signal(signal.SIGTERM); p.wait(15)
        if os.path.exists(os.path.join(old, tag, "ui.json")):
            a, b = json.loads(read("ui.json")), json.load(open(cfg + "/ui.json"))
            for k, v in a.items():
                if k in STATE or k in DROPPED: continue
                if k not in b and v in (None, [], {}, ""): continue
                if b.get(k) != v: bad.append(f"setting {k} was {json.dumps(v)[:80]}, now {json.dumps(b.get(k))[:80]}")
    except Exception as e: bad.append(f"{type(e).__name__}: {e}")
    finally:
        if p and p.poll() is None: p.kill()
        # The pid listed is the desk's shell, which ignores a TERM; its holder is the parent, and outlives the home.
        for h in json.loads(cli("holders").stdout or "[]"):
            up = subprocess.run(["ps", "-o", "ppid=", "-p", str(h["pid"])], capture_output=True, text=True).stdout.strip()
            if up and up != "1":
                os.kill(int(up), signal.SIGTERM); time.sleep(1)
                if subprocess.run(["ps", "-p", up], capture_output=True).returncode == 0: bad.append(f"its desk's holder ({up}) is still running")
        shutil.rmtree(home, ignore_errors=True)
    return tag, bad

tags = sorted(os.listdir(old), key=lambda t: [int(x) for x in t[1:].split(".")])
with ThreadPoolExecutor(3) as pool: got = list(pool.map(check, tags))
for tag, bad in got: print(("ok    " if not bad else "FAIL  ") + "from " + tag + "".join("\n        " + b for b in bad))
print("PASS" if not any(b for _, b in got) else "FAIL"); sys.exit(any(b for _, b in got))
