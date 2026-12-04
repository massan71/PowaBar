#!/usr/bin/env bash
# Builds PowaBar.app into ./build.
#
#   scripts/build-app.sh [release|debug]
#   UNIVERSAL=1 scripts/build-app.sh      # Apple silicon + Intel (used by release.sh)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
ARCH_FLAGS=()
[[ "${UNIVERSAL:-}" == "1" ]] && ARCH_FLAGS=(--arch arm64 --arch x86_64)
swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/PowaBar"
APP="build/PowaBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PowaBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/MenuBarIcon.png Resources/MenuBarIcon@2x.png "$APP/Contents/Resources/"
# Sign with the local "PowaBar Dev" certificate when present: a stable identity means macOS
# keeps the Accessibility / Automation permissions across rebuilds. Falls back to ad-hoc signing.
# The certificate made before the rename ("OpenSidebar Dev") works too.
IDENTITY="${POWABAR_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  for c in "PowaBar Dev" "OpenSidebar Dev"; do
    if security find-certificate -c "$c" >/dev/null 2>&1; then IDENTITY="$c"; break; fi
  done
fi
if [ -n "$IDENTITY" ] && security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$IDENTITY" --identifier io.github.massan71.powabar "$APP"
else
  echo "Note: no \"PowaBar Dev\" certificate found, signing ad-hoc (permissions reset on every rebuild)."
  codesign --force --sign - "$APP"
fi
echo "Built $APP"
echo "Install:  cp -R \"$APP\" /Applications/ && open /Applications/PowaBar.app"
