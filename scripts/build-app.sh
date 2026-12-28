#!/bin/zsh
# Baut MacCortex und setzt daraus ein startfähiges macOS-App-Bundle zusammen.
#
#   scripts/build-app.sh            # Release-Build nach build/MacCortex.app
#   scripts/build-app.sh debug      # Debug-Build
#   scripts/build-app.sh --open     # bauen und danach starten
#   scripts/build-app.sh --install  # bauen und installieren (für „Beim Anmelden starten“): ersetzt die
#                                   # vorhandene App in /Applications (z. B. aus dem DMG), sonst ~/Applications
#
# Signatur, in dieser Reihenfolge: die Identität aus MACCORTEX_SIGN_IDENTITY (z. B. später die Developer ID),
# sonst ein gültiges „Apple Development“-Zertifikat, sonst „MacCortex Local Signing“
# (siehe scripts/create-signing-identity.sh), andernfalls ad hoc.
# Die App wird OHNE Entitlements ausgeliefert, d. h. ohne App-Sandbox.

set -euo pipefail

cd "${0:A:h}/.."

CONFIG="release"
OPEN_AFTER_BUILD=0
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    debug|release) CONFIG="$arg" ;;
    --open) OPEN_AFTER_BUILD=1 ;;
    --install) INSTALL=1 ;;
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
# App-Icon (erzeugt mit scripts/make-icon.swift, liegt fertig im Repo).
cp "Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

# Übersetzungen ins Haupt-Bundle: Dort sucht SwiftUI (Text("…")) und String(localized:).
# Schlüssel sind die englischen Texte; der Katalog liefert de.lproj, InfoPlist.strings kommt dazu.
echo "▸ Übersetzungen kompilieren …"
xcrun xcstringstool compile "Resources/Localizable.xcstrings" --output-directory "$APP_DIR/Contents/Resources"
for lproj in Resources/*.lproj(N); do
  ditto "$lproj" "$APP_DIR/Contents/Resources/${lproj:t}"
done

# SwiftPM-Ressourcenbundles (falls vorhanden) mitnehmen.
for bundle in "$BIN_DIR"/*.bundle(N); do
  cp -R "$bundle" "$APP_DIR/Contents/Resources/"
done

# Ein gültiges „Apple Development“-Zertifikat (kostenlos über die Apple-ID in Xcode) hat Vorrang:
# Über seine Team-ID erkennt der Schlüsselbund die App nach jedem Neubau wieder – ohne Kennwort-Abfrage.
APPLE_DEV_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Apple Development: .*\)"$/\1/p' | head -n 1 || true)"
SIGN_IDENTITY="${MACCORTEX_SIGN_IDENTITY:-${APPLE_DEV_IDENTITY:-MacCortex Local Signing}}"
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$SIGN_IDENTITY\""; then
  echo "▸ Signieren mit „$SIGN_IDENTITY“ (ohne Sandbox) …"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP_DIR"
else
  echo "⚠︎ Identität „$SIGN_IDENTITY“ nicht gefunden – Ad-hoc-Signatur."
  echo "  macOS fragt dann nach jedem Update erneut nach Ordnerzugriffen. Abhilfe: scripts/create-signing-identity.sh"
  codesign --force --sign - --timestamp=none "$APP_DIR"
fi

echo "✓ Fertig: $APP_DIR"

# Laufende Instanz beenden, damit die neue Version übernommen wird – und abwarten, ob das klappt.
# Ist in MacCortex gerade ein Dialog offen, ignoriert die App die Aufforderung; dann würde
# „open“ nur die alte Version nach vorn holen. Zwangsbeenden gibt es bewusst nicht (z. B. laufender Export).
quit_running_app() {
  local pattern="/${APP_NAME}.app/Contents/MacOS/${APP_NAME}"
  pgrep -f "$pattern" >/dev/null || return 0
  echo "▸ Laufendes ${APP_NAME} beenden …"
  osascript -e "tell application id \"com.netlusche.MacCortex\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do
    pgrep -f "$pattern" >/dev/null || return 0
    sleep 0.5
  done
  echo "✗ ${APP_NAME} lässt sich nicht beenden – vermutlich ist dort ein Dialog offen." >&2
  echo "  Dialog schließen oder ${APP_NAME} beenden und das Skript erneut starten. Der Build liegt in build/." >&2
  exit 1
}

if [[ $INSTALL -eq 1 || $OPEN_AFTER_BUILD -eq 1 ]]; then
  quit_running_app
fi

if [[ $INSTALL -eq 1 ]]; then
  # Es soll nur eine MacCortex-App geben: Liegt schon eine in /Applications (etwa aus dem DMG), wird sie ersetzt.
  if [[ -d "/Applications/${APP_NAME}.app" ]]; then
    TARGET_DIR="/Applications"
  else
    TARGET_DIR="$HOME/Applications"
  fi
  TARGET="$TARGET_DIR/${APP_NAME}.app"
  mkdir -p "$TARGET_DIR"
  # Nur die eigene, zuvor installierte App wird ersetzt. Verschieben statt kopieren,
  # damit macOS nicht zwei Kopien derselben App kennt (doppelte Spotlight-Treffer).
  rm -rf "$TARGET"
  mv "$APP_DIR" "$TARGET"
  echo "✓ Installiert: $TARGET"
  if [[ "$TARGET_DIR" == "/Applications" && -d "$HOME/Applications/${APP_NAME}.app" ]]; then
    echo "⚠︎ Zweite Kopie in ~/Applications – bitte entfernen, sonst weiß macOS nicht, welche es startet." >&2
  fi
  APP_DIR="$TARGET"
fi

if [[ $OPEN_AFTER_BUILD -eq 1 ]]; then
  open "$APP_DIR"
fi
