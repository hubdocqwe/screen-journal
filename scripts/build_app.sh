#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/toolchain_env.sh
source "$ROOT/scripts/toolchain_env.sh"

APP_NAME="屏迹"
EXEC_NAME="ScreenJournal"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
APP="$DIST_DIR/$APP_NAME.app"
SDK="$SJ_RESOLVED_SDK"
RESOURCE_DIR="$SJ_RESOLVED_RESOURCE_DIR"
MODULE_CACHE="$SJ_MODULE_CACHE_DIR"
OPT="${SJ_OPT:--O}"

SIGN_KEYCHAIN="$HOME/Library/Keychains/ScreenJournal.keychain-db"
SIGN_KEYCHAIN_PASS="screenjournal"

mkdir -p "$BUILD_DIR" "$DIST_DIR"

# Icon
if [ ! -f "$ROOT/Resources/AppIcon.icns" ] || [ "${REGEN_ICON:-0}" = "1" ]; then
  "$ROOT/scripts/make_icon.sh"
fi

# Stable local self-signed signing identity (falls back to ad-hoc if not set up)
USE_CERT=0
if [ "${SJ_SIGN_IDENTITY:-}" != "-" ] && [ -f "$SIGN_KEYCHAIN" ] \
  && security find-certificate -c "ScreenJournal Local Signing" "$SIGN_KEYCHAIN" >/dev/null 2>&1; then
  USE_CERT=1
fi

echo "==> Compiling Swift sources (opt: $OPT, signed: $USE_CERT)"
echo "    SDK: $SDK"
SOURCES=()
while IFS= read -r line; do
  SOURCES+=("$line")
done < <(find "$ROOT/Sources/ScreenJournal" -name '*.swift' | sort)

swiftc "$OPT" -target x86_64-apple-macos14.0 -sdk "$SDK" \
  -resource-dir "$RESOURCE_DIR" \
  -module-cache-path "$MODULE_CACHE" \
  -parse-as-library -lsqlite3 \
  -o "$BUILD_DIR/$EXEC_NAME" "${SOURCES[@]}"

echo "==> Assembling app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/$EXEC_NAME" "$APP/Contents/MacOS/$EXEC_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing"
if [ "$USE_CERT" = "1" ]; then
  security unlock-keychain -p "$SIGN_KEYCHAIN_PASS" "$SIGN_KEYCHAIN" >/dev/null 2>&1 || true
  codesign --force --keychain "$SIGN_KEYCHAIN" --sign "ScreenJournal Local Signing" \
    --identifier "com.hubdocqwe.screenjournal" "$APP"
else
  codesign --force --sign "-" --identifier "com.hubdocqwe.screenjournal" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "codesign verified"
echo "Built: $APP"
