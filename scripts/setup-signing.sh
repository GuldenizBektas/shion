#!/bin/zsh
# Optional, one time: creates a local self-signed code-signing certificate ("Shion Local Signing")
# in your login keychain. Builds signed with it keep the same identity, so macOS remembers the
# Accessibility permission across updates. The certificate only exists on this Mac.
set -euo pipefail
NAME="Shion Local Signing"

if security find-identity 2>/dev/null | grep -q "\"$NAME\""; then
  echo "'$NAME' already exists."; exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -days 3650 -config "$TMP/cert.cnf" 2>/dev/null
PASS=$(openssl rand -hex 12)
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/shion.p12" \
  -passout "pass:$PASS" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/shion.p12" -passout "pass:$PASS"
security import "$TMP/shion.p12" -k ~/Library/Keychains/login.keychain-db -P "$PASS" -T /usr/bin/codesign

echo "Created '$NAME'."
echo "On the next build macOS asks whether codesign may use this key: enter your login password"
echo "and choose 'Always Allow'."
