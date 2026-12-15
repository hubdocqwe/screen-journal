#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/toolchain_env.sh
source "$ROOT/scripts/toolchain_env.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$ROOT/build"

swiftc -O -target x86_64-apple-macos14.0 -sdk "$SJ_RESOLVED_SDK" \
  -resource-dir "$SJ_RESOLVED_RESOURCE_DIR" \
  -module-cache-path "$SJ_MODULE_CACHE_DIR" \
  -o "$ROOT/build/make_icon" "$ROOT/scripts/make_icon.swift"
"$ROOT/build/make_icon" "$WORK/icon.png" >/dev/null

mkdir -p "$WORK/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$WORK/icon.png" --out "$WORK/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$WORK/icon.png" --out "$WORK/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$ROOT/Resources/AppIcon.icns"
echo "Generated $ROOT/Resources/AppIcon.icns"
