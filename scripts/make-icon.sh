#!/usr/bin/env bash
# Builds Resources/AppIcon.icns from Resources/AppIcon-1024.png using sips + iconutil.
#
# The source of truth is Resources/AppIcon.icon, a layered Icon Composer document
# (unmasked square, emerald automatic gradient background + one white leaf layer).
# When Icon Composer's `ictool` (Xcode 27+) is available we re-render the 1024 px
# master from it so Liquid Glass masking/highlights come from the system renderer;
# otherwise the checked-in AppIcon-1024.png is used as-is (e.g. older CI runners).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/Resources/AppIcon-1024.png"
ICON="$ROOT/Resources/AppIcon.icon"
OUT="$ROOT/Resources/AppIcon.icns"
ICTOOL="$(xcode-select -p 2>/dev/null || true)/../Applications/Icon Composer.app/Contents/Executables/ictool"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [[ -d "$ICON" && -x "$ICTOOL" ]]; then
  if "$ICTOOL" "$ICON" --export-image --output-file "$SRC" \
      --platform macOS --rendition Default --width 1024 --height 1024 --scale 1 >/dev/null 2>&1; then
    echo "rendered $SRC from AppIcon.icon"
  else
    echo "warning: ictool render failed, keeping existing $SRC" >&2
  fi
fi

if [[ ! -f "$SRC" ]]; then
  echo "error: missing $SRC" >&2
  exit 1
fi

ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$OUT"
echo "built $OUT"
