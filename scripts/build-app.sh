#!/usr/bin/env bash
# Builds Project Coldfall.app — a real macOS bundle you can double-click, keep in
# /Applications and pin to the Dock.
#
# This matters beyond polish. A binary launched from a terminal inherits that
# terminal's environment, which is how a stray CLAUDECODE variable can leak in
# and stop a nested agent session from starting. A bundle launched from Finder
# gets a clean environment from launchd instead.
set -euo pipefail

cd "$(dirname "$0")/../app"
DEST="${1:-$HOME/Applications}/Project Coldfall.app"
# Assembled here and moved into place only once it's whole: a failed build or
# copy leaves the installed app exactly as it was.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Project Coldfall.app"
VERSION="$(git -C .. describe --tags --always 2>/dev/null || echo 0.1.0)"
SOURCE_ROOT="$(cd .. && pwd)"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Ghostty's terminal goes in when scripts/ghostty-kit.sh has built its
# library on this Mac (see Package.swift). Without it, or with
# COLDFALL_GHOSTTY=0, the app is built with SwiftTerm alone, as it always was.
if [ "${COLDFALL_GHOSTTY:-}" != "0" ] && [ -d Vendor/GhosttyKit.xcframework ]; then
  export COLDFALL_GHOSTTY=1
  echo "building, with Ghostty's terminal…"
else
  export COLDFALL_GHOSTTY=0
  echo "building…"
fi
# A build that didn't finish stops here. (SwiftPM can report a build-database
# error after a complete build on a synced folder; "Build complete!" is what
# counts.)
LOG="$STAGE/build.log"
if swift build -c release >"$LOG" 2>&1 || grep -q "Build complete!" "$LOG"; then
  grep -vE "build database|^\[" "$LOG" || true
else
  grep -vE "^\[" "$LOG" | tail -30
  echo "build failed; the installed app is untouched"
  exit 1
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Ghostty is MIT licensed: its notice travels with any build that links it.
if [ "$COLDFALL_GHOSTTY" = "1" ] && [ -f Vendor/ghostty-src/LICENSE ]; then
  cp Vendor/ghostty-src/LICENSE "$APP/Contents/Resources/Ghostty-LICENSE.txt"
fi
cp .build/release/Coldfall "$APP/Contents/MacOS/Coldfall"
# Ship the headless core alongside it, so `coldfall-cli` is available without a
# second build.
cp .build/release/coldfall-cli "$APP/Contents/MacOS/coldfall-cli"
# Keeps desks running when the app quits (see Holder in ColdfallCore).
cp .build/release/coldfall-holder "$APP/Contents/MacOS/coldfall-holder"

# Shortcuts and Siri: the actions in Intents.swift, described in
# Metadata.appintents, made by Xcode's tool from the constants the compiler
# wrote beside the build (see Package.swift). Without Xcode the app is the
# same, with nothing offered to Shortcuts.
if AIP="$(xcrun --find appintentsmetadataprocessor 2>/dev/null)"; then
  # The app target's only (Swift Build names its folder Coldfall-p.build;
  # the older build system, Coldfall.build).
  CONSTS="$(find "$PWD/.build" -name '*.swiftconstvalues' \( -path '*/Coldfall-p.build/*' -o -path '*/Coldfall.build/*' \) 2>/dev/null)"
  if [ -n "$CONSTS" ]; then
    printf '%s\n' "$CONSTS" > "$STAGE/consts.txt"
    ls "$PWD"/Sources/Coldfall/*.swift > "$STAGE/sources.txt"
    if "$AIP" --output "$APP/Contents/Resources" \
         --toolchain-dir "$(dirname "$(dirname "$(dirname "$AIP")")")" --module-name Coldfall \
         --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
         --platform-family macOS --deployment-target 13.0 --target-triple "$(uname -m)-apple-macos13.0" \
         --source-file-list "$STAGE/sources.txt" --swift-const-vals-list "$STAGE/consts.txt" \
         --binary-file "$APP/Contents/MacOS/Coldfall" --force >"$STAGE/intents.log" 2>&1 \
       && [ -f "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" ]; then
      echo "  Shortcuts actions included"
    else
      tail -5 "$STAGE/intents.log"; echo "  (no Shortcuts actions: Xcode's tool failed; the app is otherwise the same)"
    fi
  else
    echo "  (no Shortcuts actions: the build left no constants to read)"
  fi
else
  echo "  (no Shortcuts actions: they need Xcode installed to build)"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>                 <string>Project Coldfall</string>
  <key>CFBundleDisplayName</key>          <string>Project Coldfall</string>
  <key>CFBundleIdentifier</key>           <string>dev.projectcoldfall.app</string>
  <key>CFBundleExecutable</key>           <string>Coldfall</string>
  <key>CFBundleIconFile</key>             <string>AppIcon</string>
  <key>CFBundlePackageType</key>          <string>APPL</string>
  <key>CFBundleShortVersionString</key>   <string>${VERSION}</string>
  <key>CFBundleVersion</key>              <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>       <string>13.0</string>
  <key>NSHighResolutionCapable</key>      <true/>
  <!-- Terminals live here; the app is not a document editor. -->
  <key>LSApplicationCategoryType</key>    <string>public.app-category.developer-tools</string>
  <!-- Programs run in a desk are Coldfall's children, so macOS asks about the
       microphone and camera on Coldfall's behalf. Without these keys it
       doesn't ask at all: it kills the program (SIGABRT, exit 134) the moment
       it opens the mic. A meeting recorder run from a desk died that way. -->
  <key>NSMicrophoneUsageDescription</key> <string>Programs you run in a desk, such as recorders or voice tools, can use the microphone.</string>
  <key>NSLocalNetworkUsageDescription</key> <string>Programs you run in a desk can reach devices on your home network, such as a TV, a Pi or a printer.</string>
  <key>NSCameraUsageDescription</key>     <string>Programs you run in a desk can use the camera.</string>
  <!-- Finder and `open` may offer Coldfall for Markdown: it shows in the
       reader of the Coldfall that's running. Alternate: it never makes itself
       the default. -->
  <key>CFBundleDocumentTypes</key>
  <array><dict>
    <key>CFBundleTypeName</key>           <string>Markdown</string>
    <key>CFBundleTypeRole</key>           <string>Viewer</string>
    <key>LSHandlerRank</key>              <string>Alternate</string>
    <key>LSItemContentTypes</key>         <array><string>net.daringfireball.markdown</string></array>
  </dict></array>
  <!-- Where this bundle was built from, so the app can rebuild and update
       itself without the user opening a terminal. Absent in a bundle shipped
       without source, and the app says so rather than guessing. -->
  <key>DWSourceRoot</key>                 <string>${SOURCE_ROOT}</string>
  <key>DWBuiltAt</key>                    <string>${BUILT_AT}</string>
</dict>
</plist>
PLIST

if [ -f ../assets/AppIcon.icns ]; then
  cp ../assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# Coldfall Desks: what held desks answer to (see Keeper in ColdfallCore). It
# has Coldfall's own identifier on purpose, so what macOS lets Coldfall do
# holds for the desks it starts, and no Dock icon.
KEEP="$APP/Contents/Helpers/Coldfall Desks.app/Contents"
mkdir -p "$KEEP/MacOS" "$KEEP/Resources"
cp .build/release/coldfall-keeper "$KEEP/MacOS/Coldfall Desks"
cp .build/release/coldfall-holder "$KEEP/MacOS/coldfall-holder"
# One id for both, the same for every version, for good. macOS checks the home
# network permission by looking up the installed app and comparing this, so
# the keeper's copy has to match it. Changing it, or giving only one of them
# it, asks everyone again and blocks their desks until they answer.
for p in "$KEEP/MacOS/Coldfall Desks" "$APP/Contents/MacOS/Coldfall"; do
  ../scripts/fixed-uuid.py "$p" 3C01DFA1-0DE5-4B5E-8E3F-C01DFA11DE5C
done
cp "$APP/Contents/Info.plist" "$KEEP/Info.plist"
for e in "Set :CFBundleName Coldfall Desks" "Set :CFBundleDisplayName Coldfall Desks" "Set :CFBundleExecutable Coldfall Desks" \
         "Add :LSUIElement bool true" "Delete :DWSourceRoot" "Delete :DWBuiltAt" "Delete :CFBundleDocumentTypes"; do
  /usr/libexec/PlistBuddy -c "$e" "$KEEP/Info.plist"
done
[ ! -f "$APP/Contents/Resources/AppIcon.icns" ] || cp "$APP/Contents/Resources/AppIcon.icns" "$KEEP/Resources/"

# Ad-hoc signature. Without it macOS nags on every launch; with it the app runs
# on the machine that built it. Not a substitute for a Developer ID for
# distribution, and the README says so.
# Sign with the local certificate if there is one, ad-hoc otherwise.
#
# Ad-hoc is the default because it needs nothing. But an ad-hoc signature is
# a hash of the binary, and macOS remembers privacy grants against the
# signature — so every rebuild re-triggers "would like to access your
# Documents folder". scripts/make-signing-cert.sh creates a stable local
# identity that fixes it; see that script for why and how to undo.
IDENTITY="Project Coldfall Local"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  # The certificate is here, so ad-hoc would be a silent downgrade that resets
  # every privacy grant: stop instead.
  if ! codesign --force --deep --sign "$IDENTITY" "$APP" 2>"$STAGE/sign.log" \
     || ! printf '%s\n' "$(codesign -dvv "$APP" 2>&1)" | grep -qx "Authority=$IDENTITY"; then
    echo "  couldn't sign with \"$IDENTITY\" (it is in the keychain), so the build stopped:"
    sed 's/^/    /' "$STAGE/sign.log"
    exit 1
  fi
  echo "  signed with \"$IDENTITY\" — permissions will persist across rebuilds"
else
  codesign --force --deep --sign - "$APP" 2>/dev/null || echo "  (unsigned — Gatekeeper will ask once)"
  echo "  ad-hoc signed — macOS will re-ask for permissions after each rebuild."
  echo "  run ./scripts/make-signing-cert.sh once to stop that."
fi

# Never swapped in under a running Coldfall or its held desks (see
# install-app.sh): then the build waits in dist/ until it's quit.
set +e
"$SOURCE_ROOT/scripts/install-app.sh" "$APP" "$(dirname "$DEST")" >"$STAGE/install.log" 2>&1
rc=$?
set -e
if [ "$rc" = 0 ]; then
  APP="$DEST"
  echo "built $APP"
elif [ "$rc" = 3 ]; then
  PENDING="$SOURCE_ROOT/dist/Project Coldfall.app"
  mkdir -p "$(dirname "$PENDING")"
  rm -rf "$PENDING"
  mv "$APP" "$PENDING"
  APP="$PENDING"
  # Not one of the apps macOS offers for a file: opened from here it would be
  # a second Coldfall beside the one that's running.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
  echo "built $APP"
  echo "  $DEST is in use (Coldfall or its held desks run from it), so it was left alone."
  echo "  to switch: quit Coldfall, then scripts/install-app.sh, then open it"
  echo "  (Coldfall's own Update and relaunch does those for you)"
  exit 0
else
  cat "$STAGE/install.log"
  echo "couldn't install the build"
  exit 1
fi
echo "  open it:    open '$APP'"
echo "  cli:        '$APP/Contents/MacOS/coldfall-cli' usage"
