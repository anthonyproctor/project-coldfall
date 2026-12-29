#!/usr/bin/env bash
# The whole release, in order, stopping at the first thing that fails.
#
#   scripts/release.sh 0.3.54 "One line for the top of the changelog entry"
#   scripts/release.sh 0.3.54 "..." --dry-run      # checks, then shows the edits; changes nothing
#   scripts/release.sh 0.3.54 "..." --skip-soak    # without the 10-minute soak run
#
# 1. preflight   main, up to date with origin, clean tree, version not tagged,
#                something under ## [Unreleased], gh and vercel present
# 2. checks      what CI runs (.github/workflows/ci.yml), starting from older versions'
#                settings (scripts/upgrade-check.py), then scripts/soak.py
# 3. commit      changelog entry, compare links, the site's softwareVersion;
#                "Release X.Y.Z" and the tag vX.Y.Z
# 4. push        main and the tag; waits for CI on that commit
# 5. build       scripts/build-app.sh, then scripts/release-zip.sh
# 6. publish     the GitHub release, notes from the changelog entry
# 7. verify      the published zip as a stranger gets it
# 8. site        vercel deploy, then the live page says X.Y.Z
#
# It never POSTs to the site's /api/check (each POST counts as an install),
# and it never restarts Coldfall: that is the person's call.
set -euo pipefail

say()  { printf '\n== %s\n' "$*"; }
fail() { printf '\nrelease: %s\n' "$*" >&2; exit 1; }
# retry TRIES WAIT command...: run it again after WAIT seconds (doubling) when
# it fails. For steps that talk to the network, which has dropped mid-release
# before (0.3.62, 0.3.64) and left a release half done.
retry() {
  local tries="$1" wait="$2" n=1; shift 2
  until "$@"; do
    [ "$n" -ge "$tries" ] && return 1
    echo "  that failed (try $n of $tries); trying again in ${wait}s" >&2
    sleep "$wait"; n=$((n + 1)); wait=$((wait * 2))
  done
}

VERSION="${1:-}"; SUMMARY="${2:-}"
[ -n "$VERSION" ] && [ -n "$SUMMARY" ] || fail 'usage: scripts/release.sh X.Y.Z "One-line summary" [--skip-soak] [--dry-run]'
shift 2
SKIP_SOAK=0; DRY=0
for a in "$@"; do
  case "$a" in
    --skip-soak) SKIP_SOAK=1 ;;
    --dry-run)   DRY=1 ;;
    *) fail "unknown option: $a" ;;
  esac
done
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version must look like 0.3.54, not $VERSION"
TAG="v$VERSION"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
TODAY="$(date +%Y-%m-%d)"
SITE="https://project-coldfall.vercel.app/"
TRAILER="Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01RG4rCmvjUavf5doqwkvTRW"

# ---------------------------------------------------------------- 1. preflight
say "1. preflight"
for t in git gh vercel swift npm python3 codesign; do
  command -v "$t" >/dev/null || fail "$t isn't on PATH"
done
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "not on main"
[ -z "$(git status --porcelain)" ] || fail "the working tree has changes; commit your work first (git status)"
git fetch -q origin main --tags
[ "$(git rev-list --count HEAD..origin/main)" = 0 ] || fail "main is behind origin/main; pull first"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && fail "$TAG is already tagged"
PREV="$(git describe --tags --abbrev=0 --match 'v[0-9]*')" || fail "no earlier release tag found"
python3 - <<'EOF' || fail "CHANGELOG.md has nothing under ## [Unreleased]"
import re, sys
s = open("CHANGELOG.md").read()
m = re.search(r"^## \[Unreleased\]\n(.*?)(?=^## \[)", s, re.S | re.M)
sys.exit(0 if m and m.group(1).strip() else 1)
EOF
echo "releasing $TAG after $PREV"

# ---------------------------------------------------------------- 2. checks (as CI)
say "2. checks"
( cd app && swift build -c release ) || fail "build failed"
( cd app && ./.build/release/coldfall-test ) || fail "tests failed"
scripts/upgrade-check.py || fail "someone who skipped versions would lose something (see above)"
scripts/send-check.py || fail "a message sent from the phone does not reach a real Claude (see above; needs claude installed)"
scripts/phone-page.sh --check || fail "web/phone changed without scripts/phone-page.sh"
( cd server && npm ci --silent && npm test ) || fail "server tests failed"
if (cd app && grep -rlE '^import (AppKit|SwiftUI|UIKit|PDFKit|SwiftTerm)' Sources/ColdfallCore/); then
  fail "ColdfallCore imported a UI framework"
fi
echo "core: Foundation only"
(
  cd app
  allowed='Sources/ColdfallCore/Assistant.swift Sources/ColdfallCore/Bridge.swift Sources/ColdfallCore/Fanout.swift'
  found=$(grep -rlnE '\.argv[[:space:]]*\(|"-p",|"--print",' Sources/ | grep -v 'Sources/ColdfallTests/' | sort || true)
  for f in $found; do
    case " $allowed " in
      *" $f "*) ;;
      *) echo "$f runs a vendor CLI with a prompt; only agent mail and fan out may"; exit 1 ;;
    esac
  done
  echo "spend guard: clean"
) || fail "spend guard"
hits=$(git ls-files -z '*.swift' '*.toml' '*.md' '*.yml' '*.sh' \
       | xargs -0 grep -InE '/Users/[a-z]' 2>/dev/null \
       | grep -v '/Users/<' || true)
[ -z "$hits" ] || { echo "$hits"; fail "an absolute home path is committed"; }
echo "privacy guard: clean"
if [ "$SKIP_SOAK" = 0 ]; then
  scripts/soak.py || fail "soak run failed (see above)"
else
  echo "soak: skipped (--skip-soak)"
fi

# ---------------------------------------------------------------- 3. release commit
# The edits, written to the paths given (the real files, or copies for --dry-run).
edit() {
  python3 - "$1" "$2" "$VERSION" "$SUMMARY" "$TODAY" "$PREV" <<'EOF'
import sys
cl_path, ix_path, ver, summary, today, prev = sys.argv[1:]
def once(s, old, new, what):
    n = s.count(old)
    if n != 1: sys.exit(f"release: {what}: expected one match, found {n}")
    return s.replace(old, new)
s = open(cl_path).read()
s = once(s, "## [Unreleased]\n", f"## [Unreleased]\n\n## [{ver}] - {today}\n\n{summary}\n", "changelog heading")
s = s.replace(f"## [{ver}] - {today}\n\n{summary}\n\n\n", f"## [{ver}] - {today}\n\n{summary}\n\n")
base = "https://github.com/anthonyproctor/project-coldfall/compare/"
s = once(s, f"[Unreleased]: {base}{prev}...HEAD",
         f"[Unreleased]: {base}v{ver}...HEAD\n[{ver}]: {base}{prev}...v{ver}", "changelog links")
open(cl_path, "w").write(s)
import re
t = open(ix_path).read()
found = re.findall(r'"softwareVersion":"[^"]*"', t)
if len(found) != 1: sys.exit(f"release: softwareVersion: expected one match, found {len(found)}")
t = t.replace(found[0], f'"softwareVersion":"{ver}"')
open(ix_path, "w").write(t)
EOF
}

if [ "$DRY" = 1 ]; then
  say "3. the edits (dry run: nothing changed)"
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  cp CHANGELOG.md "$tmp/CHANGELOG.md"; cp server/public/index.html "$tmp/index.html"
  edit "$tmp/CHANGELOG.md" "$tmp/index.html"
  diff -u CHANGELOG.md "$tmp/CHANGELOG.md" || true
  diff -u server/public/index.html "$tmp/index.html" || true
  echo; echo "dry run done: checks passed, nothing was committed, tagged, pushed or published."
  exit 0
fi

say "3. release commit"
edit CHANGELOG.md server/public/index.html
git add CHANGELOG.md server/public/index.html
git commit -q -m "Release $VERSION" -m "$TRAILER"
git tag "$TAG"
SHA="$(git rev-parse HEAD)"
echo "committed ${SHA:0:7}, tagged $TAG"

# ---------------------------------------------------------------- 4. push, wait for CI
say "4. push and CI"
retry 5 15 git push -q origin main "$TAG" || fail "couldn't push main and $TAG; when the network is back: git push origin main $TAG, then the steps after 4 by hand"
RUN=""
for _ in $(seq 1 30); do
  RUN="$(gh run list --workflow ci.yml --commit "$SHA" --limit 1 --json databaseId -q '.[0].databaseId' 2>/dev/null || true)"
  [ -n "$RUN" ] && break
  sleep 5
done
[ -n "$RUN" ] || fail "no CI run appeared for ${SHA:0:7}"
# A dropped connection also ends `gh run watch` with an error, so ask the run
# itself how it ended before calling it a CI failure.
ci=""
for _ in $(seq 1 5); do
  gh run watch "$RUN" >/dev/null 2>&1 || true
  ci="$(retry 4 10 gh run view "$RUN" --json status,conclusion -q '.status + " " + .conclusion' 2>/dev/null || true)"
  case "$ci" in "completed success") break ;; completed*) fail "CI failed ($ci): gh run view $RUN --log-failed" ;; esac
  echo "  lost track of CI run $RUN (${ci:-no answer}); watching again"
  sleep 15
done
[ "$ci" = "completed success" ] || fail "couldn't tell how CI run $RUN ended: gh run view $RUN"
echo "CI passed (run $RUN)"

# ---------------------------------------------------------------- 5. build and zip
say "5. build"
# Built in dist/, never over the app in ~/Applications: Coldfall and its held
# desks are probably running from there (see scripts/install-app.sh).
scripts/build-app.sh "$PWD/dist"
APP="$PWD/dist/Project Coldfall.app"
got="$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)"
[ "$got" = "$TAG" ] || fail "the bundle says $got, not $TAG"
scripts/release-zip.sh "$APP"
ZIP="dist/Project-Coldfall.app.zip"
[ -f "$ZIP" ] || fail "no $ZIP"

# ---------------------------------------------------------------- 6. publish
say "6. GitHub release"
NOTES="$(mktemp)"
python3 - "$VERSION" > "$NOTES" <<'EOF'
import sys
v = sys.argv[1]; s = open("CHANGELOG.md").read()
a = s.index(f"## [{v}]"); b = s.index("\n## [", a + 1)
print(s[a:b].split("\n", 1)[1].strip())
EOF
[ -s "$NOTES" ] || fail "empty release notes"
# If an earlier try created the release but the upload dropped, put the zip on it.
publish() {
  if gh release view "$TAG" >/dev/null 2>&1; then gh release upload "$TAG" "$ZIP" --clobber
  else gh release create "$TAG" "$ZIP" --title "$VERSION" --notes-file "$NOTES"; fi
}
retry 4 15 publish || fail "couldn't publish the GitHub release for $TAG (the tag is pushed; rerun: gh release create $TAG $ZIP)"
rm -f "$NOTES"

# ---------------------------------------------------------------- 7. verify the download
say "7. verify the published zip"
V="$(mktemp -d)"
(
  cd "$V"
  retry 4 15 gh release download "$TAG" -R anthonyproctor/project-coldfall -p "Project-Coldfall.app.zip" --clobber
  unzip -q Project-Coldfall.app.zip
  codesign --verify --deep --strict "Project Coldfall.app"
  # A home path, not the bare user name: the project's own public GitHub
  # address (github.com/<owner>/project-coldfall) is in the app on purpose,
  # for update links, and the owner may share the builder's user name.
  if grep -rlaF "$HOME" "Project Coldfall.app" >/dev/null || grep -rlaF "/Users/$USER" "Project Coldfall.app" >/dev/null; then
    echo "the download contains $HOME or /Users/$USER"; exit 1
  fi
  dv="$(defaults read "$V/Project Coldfall.app/Contents/Info.plist" CFBundleShortVersionString)"
  [ "$dv" = "$TAG" ] || { echo "the download says $dv"; exit 1; }
) || fail "the published zip didn't verify (left in $V)"
rm -rf "$V"
latest="$(retry 4 10 gh api repos/anthonyproctor/project-coldfall/releases/latest -q .tag_name || true)"
[ "$latest" = "$TAG" ] || fail "GitHub's latest release is $latest, not $TAG"
echo "download: signature ok, no home path or user name, version $TAG, marked latest"

# ---------------------------------------------------------------- 8. site
say "8. site"
# Read the whole page first: `grep -q` stops at the match, curl then fails
# writing the rest, and pipefail called a good site bad (0.3.55).
# --max-time: curl once hung on connect for minutes (0.3.64).
site_ok() { local page; page="$(curl -fsS --max-time 20 "$SITE")" || return 1; grep -qF "\"softwareVersion\":\"$VERSION\"" <<<"$page"; }
deploy() { ( cd server && vercel deploy --prod --yes >/dev/null ); }
retry 3 20 deploy || fail "vercel deploy failed three times; when the network is back: cd server && vercel deploy --prod --yes"
ok=0
for _ in $(seq 1 6); do site_ok && { ok=1; break; }; sleep 10; done
if [ "$ok" = 0 ]; then
  echo "the site doesn't say $VERSION yet; deploying once more"
  retry 3 20 deploy || fail "vercel deploy failed; cd server && vercel deploy --prod --yes"
  for _ in $(seq 1 6); do site_ok && { ok=1; break; }; sleep 10; done
fi
[ "$ok" = 1 ] || fail "the site still doesn't say $VERSION"
echo "site says $VERSION"

# ---------------------------------------------------------------- 9. done
say "released $TAG"
echo "  https://github.com/anthonyproctor/project-coldfall/releases/tag/$TAG"
echo "  built app: $APP"
echo "Coldfall was NOT restarted, and the app in ~/Applications is unchanged."
echo "To switch: quit Coldfall, then scripts/install-app.sh, then open it."
