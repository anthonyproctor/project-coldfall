#!/usr/bin/env bash
# Builds coldfall-hub on an always-on Linux machine (the mini PC) and keeps it
# running as a user service. Run it there, from a checkout of this repo:
#
#   scripts/hub-install.sh
#
# Then, from the Mac: coldfall-cli remote hub <this machine>  (gives it the
# Mac's address and key, and prints the link to open on the phone).
#
# Needs Swift (swift.org/install/linux), and tmux and rsync for the desks.
set -euo pipefail
cd "$(dirname "$0")/../app"

command -v swift >/dev/null || { echo "Swift isn't installed here: see https://www.swift.org/install/linux/"; exit 1; }
for t in tmux rsync; do command -v "$t" >/dev/null || echo "note: $t isn't installed; remote desks need it (sudo apt install $t)"; done

swift build -c release --product coldfall-hub
mkdir -p "$HOME/.local/bin"
install -m 755 .build/release/coldfall-hub "$HOME/.local/bin/coldfall-hub"

unit="$HOME/.config/systemd/user/coldfall-hub.service"
mkdir -p "$(dirname "$unit")"
cat > "$unit" <<'UNIT'
[Unit]
Description=Project Coldfall hub: the phone page for this machine's desks and the Mac's
After=network-online.target

[Service]
ExecStart=%h/.local/bin/coldfall-hub
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
systemctl --user daemon-reload
systemctl --user enable coldfall-hub >/dev/null
systemctl --user restart coldfall-hub
# A user service stops at logout unless the user lingers.
if ! loginctl show-user "$USER" -p Linger 2>/dev/null | grep -q yes; then
  echo "To keep it running when nobody is logged in: sudo loginctl enable-linger $USER"
fi
echo "coldfall-hub is running. Logs: journalctl --user -u coldfall-hub -f"
