#!/usr/bin/env bash
# The phone page (web/phone) as Swift, so a bare `swift build` has it too: the
# app is one binary with no resource bundle. Run it after changing anything in
# web/phone. `--check` changes nothing and fails if it wasn't (CI does).
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - "${1:-}" <<'PY'
import glob, re, sys
W, OUT = "web/phone/", "app/Sources/ColdfallCore/InboxPage.swift"
read = lambda f: open(W + f, encoding="utf-8").read()
def put(s, mark, text):
    if s.count(mark) != 1: sys.exit(f"phone-page: {mark} should be there once, not {s.count(mark)} times")
    return s.replace(mark, text)
page = put(read("page.html"), "/*STYLE*/\n", read("style.css"))
page = put(page, "/*SCRIPT*/\n", "".join(read(f[len(W):]) for f in sorted(glob.glob(W + "js/*.js"))))
parts = {"pageTemplate": page, "manifest": read("manifest.webmanifest"), "worker": read("worker.js"),
         "glassesPage": read("glasses.html"), "askPage": read("ask.html")}
out = read("InboxPage.swift.in")
for name, text in parts.items():
    # These two would end the Swift string, or put Swift into it.
    for bad in ('"""#', "\\#"):
        if bad in text: sys.exit(f"phone-page: {name} has {bad} in it")
    out = put(out, "@@" + name + "@@\n", text)
if sys.argv[1] == "--check":
    if open(OUT, encoding="utf-8").read() != out: sys.exit("phone-page: InboxPage.swift isn't what web/phone makes. Run scripts/phone-page.sh.")
    print("phone page: up to date")
else:
    open(OUT, "w", encoding="utf-8").write(out); print(f"{OUT}: {len(page)} characters of page")
PY
