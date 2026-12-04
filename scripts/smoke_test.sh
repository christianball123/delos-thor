#!/bin/bash
# Tests the AppImage in a clean Fedora 44 arm64 container (the base ArmadaOS is built on): no build tools, no Qt,
# no SDL, no FFmpeg, just a desktop's usual graphics/X libraries. Fails if anything the AppImage needs is missing.
#   scripts/smoke_test.sh APPIMAGE OUT_DIR      (OUT_DIR gets the logs and screenshots)
set -euo pipefail
IMG="$(readlink -f "$1")"; OUT="$(mkdir -p "$2" && readlink -f "$2")"
KIT="$(readlink -f "$(dirname "$(readlink -f "$0")")/..")"
T="$(mktemp -d)"
(cd "$T" && "$IMG" --appimage-extract >/dev/null)
cp "$KIT/scripts/smoke_inside.sh" "$T/"
docker run --rm -v "$T:/t" -v "$OUT:/out" "${SMOKE_IMAGE:-fedora:44}" bash /t/smoke_inside.sh
