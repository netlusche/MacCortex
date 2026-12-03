#!/bin/zsh
# Baut MacCortex (Release) und packt die App in ein Disk Image zum Weitergeben.
#
#   scripts/make-dmg.sh      # → build/MacCortex-<Version>.dmg
#
# Im DMG liegen MacCortex.app und eine Verknüpfung zu „Programme“ (zum Hineinziehen).
# Signiert wird wie in build-app.sh (MACCORTEX_SIGN_IDENTITY). Ohne Developer ID und Notarisierung
# blockiert macOS die App auf anderen Macs zunächst – dort hilft Systemeinstellungen →
# Datenschutz & Sicherheit → „Dennoch öffnen“ (siehe README, Abschnitt Installation).

set -euo pipefail

cd "${0:A:h}/.."

APP_NAME="MacCortex"
VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
DMG="build/${APP_NAME}-${VERSION}.dmg"

scripts/build-app.sh

WORK="$(mktemp -d)"
trap 'hdiutil detach "$WORK/mnt" -quiet 2>/dev/null || true; rm -rf "$WORK"' EXIT

echo "▸ Disk Image anlegen …"
# Erst beschreibbar, damit das Volume-Icon gesetzt werden kann; danach komprimiert und schreibgeschützt.
hdiutil create -quiet -size 200m -fs HFS+ -volname "$APP_NAME $VERSION" -ov "$WORK/rw.dmg"
mkdir -p "$WORK/mnt"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$WORK/mnt" "$WORK/rw.dmg"

ditto "build/${APP_NAME}.app" "$WORK/mnt/${APP_NAME}.app"
ln -s /Applications "$WORK/mnt/Applications"
cp "Resources/AppIcon.icns" "$WORK/mnt/.VolumeIcon.icns"
if SETFILE="$(xcrun -f SetFile 2>/dev/null)"; then
  "$SETFILE" -a C "$WORK/mnt"
fi

hdiutil detach -quiet "$WORK/mnt"
rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"

SIGN_IDENTITY="${MACCORTEX_SIGN_IDENTITY:-MacCortex Local Signing}"
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$SIGN_IDENTITY\""; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$DMG"
fi

echo "✓ Fertig: $DMG ($(du -h "$DMG" | cut -f1))"
