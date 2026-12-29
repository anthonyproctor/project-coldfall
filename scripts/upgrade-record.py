#!/usr/bin/env python3
"""Have an old Coldfall write its own settings, for upgrade-check.py to start the new one from.

  scripts/upgrade-record.py v0.3.55      # builds that version in a throwaway copy; a few minutes

Run once for a version worth keeping (one that changed what's stored). It
builds the tag, runs it in a throwaway home with stand-in desks, turns every
on/off setting the other way, lets it run again so what is kept is what that
version itself wrote, and saves the result under scripts/upgrade/<version>/.
Nothing real is read: the home is made up, and the paths in it are @HOME@.
"""
import json, os, shutil, signal, subprocess, sys, tempfile, time

tag = sys.argv[1]; root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
work = tempfile.mkdtemp(prefix="cfold.", dir="/tmp"); src = os.path.join(work, "src"); home = os.path.join(work, "h")
run = lambda *a, **k: subprocess.run(a, check=True, **k)
try:
    os.makedirs(home + "/.config/coldfall"); os.makedirs(home + "/w/api"); os.makedirs(home + "/w/docs")
    run("git", "-C", root, "worktree", "add", "-q", "--detach", src, tag)
    run("nice", "-n", "15", "swift", "build", "-c", "release", "-j", "4", cwd=src + "/app", stdout=subprocess.DEVNULL)
    built = src + "/app/.build/release/"
    env = {"PATH": "/usr/bin:/bin", "HOME": home, "CFFIXED_USER_HOME": home, "USER": "demo", "SHELL": "/bin/zsh", "TERM": "xterm",
           "COLDFALL_UPDATE_URL": "http://127.0.0.1:9", "COLDFALL_INBOX_TEST_PORT": "47311"}
    toml = home + "/.config/coldfall/desks.toml"; ui = home + "/.config/coldfall/ui.json"
    open(toml, "w").write(f'''[theme]
mode = "dark"

[desk.api]
group = "Work"
runtime = "claude"
cwd = "{home}/w/api"
command = "cat"
default = true

[desk.docs]
group = "Work"
runtime = "claude"
model = "opus"
cwd = "{home}/w/docs"

[desk.notes]
runtime = "codex"
cwd = "{home}/w/docs"

[desk.sh]
runtime = "shell"
cwd = "{home}/w"
''')
    def once(secs):
        p = subprocess.Popen([built + "Coldfall"], env=env, cwd=home, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(4); subprocess.run([built + "coldfall-cli", "open", "api"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
        time.sleep(secs)
        if p.poll() is not None: sys.exit(f"{tag} ended by itself ({p.returncode})")
        p.send_signal(signal.SIGTERM); p.wait(15)
    once(4)
    j = json.load(open(ui)) if os.path.exists(ui) else {}
    # The other way round, so a setting that is lost can't pass for its default.
    # Not the ones that reach outside a throwaway home.
    for k, v in j.items():
        if isinstance(v, bool) and not k.lower().startswith(("inbox", "push")): j[k] = not v
    if j: json.dump(j, open(ui, "w")); once(4)
    desks = json.loads(subprocess.run([built + "coldfall-cli", "desks"], env=env, capture_output=True, text=True, timeout=20).stdout)
    # The list doesn't say a desk's model, and older versions started it without: as written above.
    for d in desks:
        if d["name"] == "docs": d["model"] = "opus"
    out = os.path.join(root, "scripts/upgrade", tag); shutil.rmtree(out, ignore_errors=True); os.makedirs(out)
    real = os.path.realpath(home)
    def keep(name, text): open(os.path.join(out, name), "w").write(text.replace("\\/", "/").replace(real, "@HOME@").replace(home, "@HOME@"))
    for f in ("desks.toml", "ui.json"):
        p = home + "/.config/coldfall/" + f
        if os.path.exists(p): keep(f, open(p).read())
    keep("listed.json", json.dumps(desks, indent=1, sort_keys=True))
    print(tag, "recorded:", ", ".join(sorted(os.listdir(out))), f"({len(j)} settings, {len(desks)} desks)")
finally:
    subprocess.run(["pkill", "-f", work + "/"]); subprocess.run(["git", "-C", root, "worktree", "remove", "--force", src], stderr=subprocess.DEVNULL); shutil.rmtree(work, ignore_errors=True)
