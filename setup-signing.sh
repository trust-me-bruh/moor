#!/bin/bash
# Makes a certificate for signing your own builds of Moor, so macOS keeps their permissions after a rebuild.
# Run it once. It asks for no password and leaves your login keychain alone.
set -euo pipefail

name="Moor Signing"
folder="$HOME/Library/Application Support/Moor/signing"
keychain="$folder/moor.keychain-db"

if [ -e "$folder" ]; then
    echo "Signing is already set up. To start over, delete \"$folder\" and run this again."
    exit
fi

work="$(mktemp -d)"
finished=
trap 'rm -rf "$work"; [ -n "$finished" ] || rm -rf "$folder"' EXIT
umask 077
mkdir -p "$folder"

cat > "$work/config" <<EOF
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = $name
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
# Apple's own openssl, because the keychain cannot read what newer versions export.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$work/config" \
    -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null

# The key gets a keychain of its own. Only you can read the password file, which build.sh uses to unlock it.
password="$(uuidgen)"
printf '%s' "$password" > "$folder/password"
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/certificate.pem" \
    -out "$work/$name.p12" -passout "pass:$password"
security create-keychain -p "$password" "$keychain"
# No options means it does not lock itself after a while.
security set-keychain-settings "$keychain"
security import "$work/$name.p12" -k "$keychain" -P "$password" -x -T /usr/bin/codesign >/dev/null
# Lets codesign use the key without asking.
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null

cp /usr/bin/true "$work/test"
codesign --force --keychain "$keychain" --sign "$name" "$work/test" 2>/dev/null
finished=yes
echo "Ready. ./build.sh signs with it from now on."
