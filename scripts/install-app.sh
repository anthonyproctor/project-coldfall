#!/usr/bin/env bash
# Puts a built Project Coldfall.app in place, but never under a running one.
#
#   scripts/install-app.sh [built app] [folder] [--with-held-desks]
#
# Defaults: dist/Project Coldfall.app into ~/Applications.
#
# Why it waits: replacing the app's files while Coldfall (or a held desk's
# coldfall-holder) is running from them left a desk's programs refused on the
# local network ("No route to host", 2026-11-29) until the desk was restarted.
# So this refuses while Coldfall runs from the folder (exit 3, nothing changed),
# and while held desks do unless --with-held-desks says that's understood (the
# in-app Update and relaunch passes it: held desks keep running through an
# update by design, on the old build, until each is next started).
set -euo pipefail
cd "$(dirname "$0")/.."

WITH_HELD=0; args=()
for a in "$@"; do
  case "$a" in --with-held-desks) WITH_HELD=1 ;; *) args+=("$a") ;; esac
done
SRC="${args[0]:-$PWD/dist/Project Coldfall.app}"
DIR="${args[1]:-$HOME/Applications}"
TARGET="$DIR/Project Coldfall.app"

[ -d "$SRC/Contents/MacOS" ] || { echo "no built app at $SRC (run scripts/build-app.sh first)"; exit 1; }
[ "$(cd "$SRC" && pwd -P)" != "$(cd "$TARGET" 2>/dev/null && pwd -P)" ] || { echo "that is already the installed app"; exit 0; }

# Processes whose program is this target's Coldfall or coldfall-holder.
# `comm` is the program's full path on macOS; the folder's real path (with
# /tmp as /private/tmp) is what it shows.
running() {
  local real; real="$(cd "$DIR" 2>/dev/null && pwd -P)" || { echo 0; return; }
  ps -axo comm= | awk -v e="$real/Project Coldfall.app/Contents/MacOS/$1" '$0 == e' | wc -l | tr -d ' '
}

if [ "$(running Coldfall)" != 0 ]; then
  echo "Coldfall is running from $TARGET, so it was left alone."
  echo "Quit Coldfall, then: scripts/install-app.sh '$SRC' '$DIR'"
  exit 3
fi
held="$(running coldfall-holder)"
if [ "$held" != 0 ] && [ "$WITH_HELD" = 0 ]; then
  echo "$held held desk process(es) still run from $TARGET, so it was left alone."
  echo "End them (quit Coldfall and choose End), or accept that they keep the old"
  echo "build until each is next started: scripts/install-app.sh '$SRC' '$DIR' --with-held-desks"
  exit 3
fi

mkdir -p "$DIR"
tmp="$(mktemp -d "$DIR/.coldfall-install.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
ditto "$SRC" "$tmp/new.app"
if [ -d "$TARGET" ]; then
  mv "$TARGET" "$tmp/old.app"
  mv "$tmp/new.app" "$TARGET" || { mv "$tmp/old.app" "$TARGET"; echo "couldn't put the new app in place; the old one is back"; exit 1; }
else
  mv "$tmp/new.app" "$TARGET"
fi
v="$(defaults read "$TARGET/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo '?')"
echo "installed $TARGET ($v)"
[ "$held" = 0 ] || echo "  $held held desk process(es) keep the old build until each is next started"
