# Shared toolchain environment for ScreenJournal build scripts.
# shellcheck shell=bash
#
# This machine's Command Line Tools ship two module maps that both define
# `SwiftBridging` (usr/include/swift/module.modulemap and bridging.modulemap),
# which breaks Swift module imports, and the 15.x SDK interfaces were built by
# a slightly different compiler build than the installed one. To work around
# both without touching system files, we build against a small shadow resource
# directory that exposes only bridging.modulemap, and prefer the 14.5 SDK
# (built with Swift 5.10, accepted by the installed Swift 6.0.3 compiler).

CLT_ROOT="/Library/Developer/CommandLineTools"

if [ -n "${SJ_SDK:-}" ]; then
  SJ_RESOLVED_SDK="$SJ_SDK"
elif [ -d "$CLT_ROOT/SDKs/MacOSX14.5.sdk" ]; then
  SJ_RESOLVED_SDK="$CLT_ROOT/SDKs/MacOSX14.5.sdk"
else
  SJ_RESOLVED_SDK="$(xcrun --show-sdk-path)"
fi

SJ_RESOLVED_RESOURCE_DIR="$CLT_ROOT/usr/lib/swift"
if [ -f "$CLT_ROOT/usr/include/swift/module.modulemap" ] && [ -f "$CLT_ROOT/usr/include/swift/bridging.modulemap" ]; then
  SJ_SHADOW="$HOME/Library/Caches/ScreenJournalToolchainShadow"
  mkdir -p "$SJ_SHADOW/usr/lib" "$SJ_SHADOW/usr/include/swift"
  ln -sfn "$CLT_ROOT/usr/lib/swift" "$SJ_SHADOW/usr/lib/swift"
  cp -f "$CLT_ROOT/usr/include/swift/bridging" "$SJ_SHADOW/usr/include/swift/bridging"
  cp -f "$CLT_ROOT/usr/include/swift/bridging.modulemap" "$SJ_SHADOW/usr/include/swift/bridging.modulemap"
  rm -f "$SJ_SHADOW/usr/include/swift/module.modulemap"
  SJ_RESOLVED_RESOURCE_DIR="$SJ_SHADOW/usr/lib/swift"
fi

SJ_MODULE_CACHE_DIR="${SJ_MODULE_CACHE:-$HOME/Library/Caches/ScreenJournalModuleCache}"
mkdir -p "$SJ_MODULE_CACHE_DIR"
