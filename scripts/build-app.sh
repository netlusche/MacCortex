#!/bin/zsh
# Baut MacCortex und setzt daraus ein startfähiges macOS-App-Bundle zusammen.
#
#   scripts/build-app.sh            # Release-Build nach build/MacCortex.app
#   scripts/build-app.sh debug      # Debug-Build
#   scripts/build-app.sh --open     # bauen und danach starten
#
# Die App wird ad hoc signiert und OHNE Entitlements ausgeliefert, d. h. ohne App-Sandbox.

set -euo pipefail

cd "${0:A:h}/.."

CONFIG="release"
OPEN_AFTER_BUILD=0
for arg in "$@"; do
  case "$arg" in
    debug|release) CONFIG="$arg" ;;
    --open) OPEN_AFTER_BUILD=1 ;;
    *) echo "Unbekanntes Argument: $arg" >&2; exit 1 ;;
  esac
done

APP_NAME="MacCortex"
APP_DIR="build/${APP_NAME}.app"

echo "▸ swift build (${CONFIG}) …"
swift build -c "$CONFIG" --arch arm64
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

echo "▸ App-Bundle zusammensetzen …"
# Nur das eigene Build-Ergebnis wird ersetzt.
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

# SwiftPM-Ressourcenbundles (falls vorhanden) mitnehmen.
for bundle in "$BIN_DIR"/*.bundle(N); do
  cp -R "$bundle" "$APP_DIR/Contents/Resources/"
done

echo "▸ Ad-hoc-Signatur (ohne Sandbox) …"
codesign --force --sign - --timestamp=none "$APP_DIR"

echo "✓ Fertig: $APP_DIR"

if [[ $OPEN_AFTER_BUILD -eq 1 ]]; then
  open "$APP_DIR"
fi
