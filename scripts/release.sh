#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="hubdocqwe/screen-journal"
VERSION="${1:-}"

if [ -z "$VERSION" ]; then
  echo "Usage: scripts/release.sh <version>   e.g. scripts/release.sh 0.1.3"
  exit 1
fi
VERSION="${VERSION#v}"

PLIST="$ROOT/Resources/Info.plist"
CURRENT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
NEXT_BUILD=$((CURRENT_BUILD + 1))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEXT_BUILD" "$PLIST"

"$ROOT/scripts/build_app.sh"

mkdir -p "$ROOT/dist"
ZIP_NAME="ScreenJournal-v$VERSION.zip"
ZIP="$ROOT/dist/$ZIP_NAME"
rm -f "$ZIP" "$ZIP.sha256"
ditto -c -k --keepParent "$ROOT/dist/屏迹.app" "$ZIP"
(cd "$ROOT/dist" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")
HASH="$(awk '{print $1}' "$ZIP.sha256")"

# GitHub Pages update feed (reachable even when GitHub release-asset CDN is blocked)
DOCS="$ROOT/docs"
mkdir -p "$DOCS/downloads"
rm -f "$DOCS/downloads/"*.zip "$DOCS/downloads/"*.sha256
cp "$ZIP" "$ZIP.sha256" "$DOCS/downloads/"
PUBLISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat > "$DOCS/appcast.json" <<EOF
{
  "version": "$VERSION",
  "tag": "v$VERSION",
  "zip": "$ZIP_NAME",
  "sha256": "$HASH",
  "notes": "屏迹 v$VERSION",
  "published_at": "$PUBLISHED_AT"
}
EOF

cd "$ROOT"
if [ ! -d .git ]; then
  git init -q
  git branch -M main
fi
if [ -z "$(git config user.name || true)" ]; then
  git config user.name "hubdocqwe"
fi
if [ -z "$(git config user.email || true)" ]; then
  git config user.email "hubdocqwe@users.noreply.github.com"
fi
if ! git remote get-url origin >/dev/null 2>&1; then
  if ! gh repo view "$REPO" >/dev/null 2>&1; then
    gh repo create "$REPO" --public --description "屏迹：本地屏幕记录与工作回看（macOS）" --source=. --remote=origin >/dev/null
  else
    git remote add origin "https://github.com/$REPO.git"
  fi
fi

# Enable GitHub Pages from /docs once (ignore if already configured)
if ! gh api "repos/$REPO/pages" >/dev/null 2>&1; then
  gh api --method POST "repos/$REPO/pages" -f "source[branch]=main" -f "source[path]=/docs" >/dev/null 2>&1 || true
fi

git add -A
git commit -m "Release v$VERSION" >/dev/null 2>&1 || true
git tag -f "v$VERSION"
# Retry git push a few times: direct GitHub connections can be flaky here.
PUSH_OK=0
for i in 1 2 3 4 5; do
  if git push origin main >/dev/null 2>&1; then PUSH_OK=1; break; fi
  sleep 5
done
if [ "$PUSH_OK" != "1" ]; then
  echo "ERROR: git push origin main failed (network). The commit/tag/zip are local; run 'git push origin main --tags' and then:"
  echo "  gh release create v$VERSION dist/$ZIP_NAME dist/$ZIP_NAME.sha256 --repo $REPO --title '屏迹 v$VERSION' --notes '屏迹 v$VERSION'"
  exit 1
fi
for i in 1 2 3; do
  if git push origin "v$VERSION" --force >/dev/null 2>&1; then break; fi
  sleep 3
done

gh release create "v$VERSION" "$ZIP" "$ZIP.sha256" \
  --repo "$REPO" \
  --title "屏迹 v$VERSION" \
  --notes "屏迹 v$VERSION"

echo "Released v$VERSION"
echo "  Pages feed: https://hubdocqwe.github.io/screen-journal/appcast.json"
echo "  Release:    https://github.com/$REPO/releases/tag/v$VERSION"
