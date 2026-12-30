#!/bin/bash
# Optional. Creates a signing certificate on this Mac so rebuilt apps keep their Accessibility permission.
# Without it, macOS treats every rebuild as a new app. To undo: delete "SayFeather Local" in Keychain Access.
set -euo pipefail
NAME="SayFeather Local"
security find-certificate -c "$NAME" >/dev/null 2>&1 && { echo "\"$NAME\" already exists."; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT # The key only stays in your keychain.
cat > "$T/c.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
PASS=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -name "$NAME" -out "$T/c.p12" -passout "pass:$PASS"
# Only codesign may use the key.
security import "$T/c.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "Created \"$NAME\". If macOS asks to use it while building, choose Always Allow."
