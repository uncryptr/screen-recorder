#!/bin/bash
# Creates a self-signed code signing certificate "Screen Recorder Local Signing" in the login
# keychain. Builds signed with it keep the same identity, so macOS keeps the Screen Recording
# permission across rebuilds. Run once; macOS asks for your password to trust the certificate.
set -euo pipefail

NAME="Screen Recorder Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists."
    exit 0
fi

TMP="$(mktemp -d)"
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

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
# The Keychain only reads PKCS#12 files with the old algorithms, hence -legacy on OpenSSL 3+.
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:temp 2>/dev/null \
    || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:temp

security import "$TMP/id.p12" -k "$KEYCHAIN" -P temp -T /usr/bin/codesign
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
echo "Created \"$NAME\". Rebuild with scripts/build-app.sh."
