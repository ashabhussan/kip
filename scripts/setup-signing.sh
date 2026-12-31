#!/bin/zsh
# Creates a signing certificate that exists only on this Mac, in your login keychain.
# Optional. It gives every build the same signing identity. It does not stop macOS asking about the saved
# Plane token after a rebuild: the keychain also checks the exact build.
# To undo: delete "Perch Local Signing" in Keychain Access.
set -e
NAME="Perch Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then echo "Already set up."; exit 0; fi
KEYCHAIN=$(security login-keychain | sed 's/^ *"//;s/"$//')
umask 077
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
cat > $D/c.cnf <<C
[req]
distinguished_name=dn
x509_extensions=v
prompt=no
[dn]
CN=$NAME
[v]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
export P12PASS=$(uuidgen)
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config $D/c.cnf -keyout $D/k.pem -out $D/c.pem 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey $D/k.pem -in $D/c.pem -out $D/i.p12 -passout env:P12PASS
# -x: the private key cannot be exported again. -T: only codesign may use it.
security import $D/i.p12 -k "$KEYCHAIN" -P "$P12PASS" -x -T /usr/bin/codesign
echo "Created \"$NAME\"."
