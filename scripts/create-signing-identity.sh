#!/bin/zsh
# Legt eine lokale Code-Signatur-Identität („MacCortex Local Signing“) im Anmelde-Schlüsselbund an.
#
# Zweck: Mit einer festen Signatur erkennt macOS MacCortex nach jedem Neubau als dieselbe App wieder –
# Ordnerzugriffe (Dokumente, iCloud Drive) und die Freigabe als Anmeldeobjekt bleiben erhalten.
# Gilt nur auf diesem Mac; für die Weitergabe an andere ist eine Apple-Developer-ID nötig.
#
#   scripts/create-signing-identity.sh
#
# Entfernen:  security delete-identity -c "MacCortex Local Signing"

set -euo pipefail

NAME="${MACCORTEX_SIGN_IDENTITY:-MacCortex Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "✓ Identität „$NAME“ ist bereits vorhanden – nichts zu tun."
  exit 0
fi

# System-OpenSSL (LibreSSL) bevorzugen, sonst das aus dem PATH.
OPENSSL=/usr/bin/openssl
[[ -x "$OPENSSL" ]] || OPENSSL="$(command -v openssl)"

# Schlüssel entsteht nur kurz in einem privaten Temp-Ordner und wird danach sofort gelöscht.
WORK="$(mktemp -d)"
chmod 700 "$WORK"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions    = ext
prompt             = no

[ dn ]
CN = $NAME

[ ext ]
basicConstraints     = critical, CA:false
keyUsage             = critical, digitalSignature
extendedKeyUsage     = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "▸ Schlüssel und selbst signiertes Zertifikat erzeugen …"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# Einmal-Passwort nur für die temporäre PKCS#12-Datei; Verfahren, die der macOS-Import versteht.
TRANSFER_PASSWORD="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export -name "$NAME" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/identity.p12" \
  -passout "pass:$TRANSFER_PASSWORD" \
  -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1

echo "▸ In den Anmelde-Schlüsselbund importieren (Zugriff nur für codesign) …"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -f pkcs12 \
  -P "$TRANSFER_PASSWORD" -T /usr/bin/codesign

echo "✓ Identität angelegt:"
security find-identity -p codesigning "$KEYCHAIN" | grep -F "\"$NAME\"" | head -1
