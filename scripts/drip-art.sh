#!/usr/bin/env bash
# Drip's pictures (assets/drip/*.webp) as Swift, so a bare `swift build` has
# them too: the app is one binary with no resource bundle. Run it after
# changing a picture.
set -euo pipefail
cd "$(dirname "$0")/.."
out=app/Sources/Coldfall/DripArt.swift
{
  echo "// Made by scripts/drip-art.sh from assets/drip. Don't edit."
  echo "enum DripArt {"
  for f in assets/drip/*.webp; do
    printf '    static let %s = "%s"\n' "$(basename "$f" .webp)" "$(base64 -i "$f" | tr -d '\n')"
  done
  echo "}"
} > "$out"
echo "$out: $(ls assets/drip/*.webp | wc -l | tr -d ' ') pictures, $(wc -c < "$out" | tr -d ' ') bytes"
