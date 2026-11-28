#!/bin/bash
# Project Coldfall: install or update, in one line.
#
#   curl -fsSL https://project-coldfall.vercel.app/install.sh | bash
#
# What this does, and nothing else:
#   1. Asks GitHub for the latest release of anthonyproctor/project-coldfall.
#   2. Downloads Project-Coldfall.app.zip from that release.
#   3. Checks it against the SHA-256 GitHub publishes for that file, and stops
#      if they differ.
#   4. Unzips it and checks the app's code signature is intact.
#   5. Puts "Project Coldfall.app" where it already is if you have it (replacing
#      that copy), else in /Applications (or ~/Applications if you can't write
#      to /Applications), then opens it.
#
# A file curl downloads isn't marked as "downloaded from the internet", so macOS
# doesn't stop the first launch with "Apple could not verify". That check is
# Apple's notarization, which this app doesn't have yet. The SHA-256 and the
# signature check above are what stand in for it here.
#
# It never asks for your password, never runs anything from the download, and
# never touches your desks, settings or conversations. Run it again to update.
# For testing: COLDFALL_INSTALL_DIR picks the folder, COLDFALL_NO_OPEN=1 doesn't open it.
set -euo pipefail

REPO="anthonyproctor/project-coldfall"
ASSET="Project-Coldfall.app.zip"
APP="Project Coldfall.app"

say()  { printf '%s\n' "$*"; }
fail() { printf 'Project Coldfall: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "this is a Mac app; it needs macOS 13 or later."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "${major:-0}" -ge 13 ] || fail "it needs macOS 13 or later (this Mac has $(sw_vers -productVersion))."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say "Asking GitHub for the latest release..."
curl -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/$REPO/releases/latest" -o "$tmp/release.json" \
  || fail "couldn't reach GitHub. Check your connection and try again."

# plutil reads JSON and ships with every Mac, so nothing else is needed.
get() { plutil -extract "$1" raw -o - "$tmp/release.json" 2>/dev/null; }
tag="$(get tag_name)" || fail "GitHub's answer didn't name a release."
url=""; digest=""; i=0
while name="$(get "assets.$i.name")"; do
  if [ "$name" = "$ASSET" ]; then
    url="$(get "assets.$i.browser_download_url")"
    digest="$(get "assets.$i.digest" || true)"
    break
  fi
  i=$((i + 1))
done
[ -n "$url" ] || fail "release $tag has no $ASSET."
case "$url" in https://github.com/"$REPO"/releases/download/*) ;; *) fail "unexpected download address: $url" ;; esac
want="${digest#sha256:}"
[ -n "$want" ] && [ "$want" != "$digest" ] || fail "GitHub didn't publish a SHA-256 for $tag, so this won't install it. Download it by hand from https://github.com/$REPO/releases."

say "Downloading Project Coldfall $tag..."
curl -fL --progress-bar "$url" -o "$tmp/$ASSET" || fail "the download didn't finish."

got="$(shasum -a 256 "$tmp/$ASSET" | cut -d' ' -f1)"
[ "$got" = "$want" ] || fail "the download's SHA-256 ($got) isn't the one GitHub published ($want). Nothing was installed."
say "Checked: the SHA-256 matches what GitHub published."

ditto -x -k "$tmp/$ASSET" "$tmp/unzipped" || fail "couldn't unzip the download."
[ -d "$tmp/unzipped/$APP" ] || fail "the zip didn't contain $APP."
codesign --verify --deep --strict "$tmp/unzipped/$APP" 2>/dev/null || fail "the app's signature is broken. Nothing was installed."
say "Checked: the app's signature is intact."

# An update goes where the app already is, so there's never a second copy.
if [ -n "${COLDFALL_INSTALL_DIR:-}" ]; then dest="$COLDFALL_INSTALL_DIR"
elif [ -d "/Applications/$APP" ]; then dest="/Applications"
elif [ -d "$HOME/Applications/$APP" ]; then dest="$HOME/Applications"
elif [ -w /Applications ]; then dest="/Applications"
else dest="$HOME/Applications"; fi
mkdir -p "$dest"

if [ -d "$dest/$APP" ]; then
  # Moved aside, not deleted, until the new one is in place.
  mv "$dest/$APP" "$tmp/previous.app" || fail "couldn't move the old copy in $dest aside."
  if ! mv "$tmp/unzipped/$APP" "$dest/$APP"; then
    mv "$tmp/previous.app" "$dest/$APP"
    fail "couldn't put the new copy in $dest; the old one is back."
  fi
  say "Updated $dest/$APP to $tag."
else
  mv "$tmp/unzipped/$APP" "$dest/$APP" || fail "couldn't put the app in $dest."
  say "Installed $dest/$APP ($tag)."
fi

if pgrep -x Coldfall >/dev/null 2>&1; then
  say "Project Coldfall is running; quit and reopen it to use $tag. Held desks keep running through that."
elif [ "${COLDFALL_NO_OPEN:-}" != "1" ]; then
  open "$dest/$APP"
fi
say "Run the same line again any time to update."
