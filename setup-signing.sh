#!/bin/bash
# Makes a certificate for signing your own builds of Moor, so macOS keeps their permissions after a rebuild.
# Run it once. The certificate and its private key stay in your login keychain.
set -euo pipefail

name="Moor Signing"
keychain="$(security login-keychain | tr -d ' "')"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if security find-identity -p codesigning "$keychain" | grep -qF "\"$name\""; then
    echo "\"$name\" is already in your login keychain."
else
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
    password="$(uuidgen)"
    # Apple's own openssl, because the keychain cannot read what newer versions export.
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$work/config" \
        -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/certificate.pem" \
        -out "$work/$name.p12" -passout "pass:$password"
    # macOS calls the key by this file's name when it asks to use it. -x keeps the private key from being exported again.
    security import "$work/$name.p12" -k "$keychain" -P "$password" -x -T /usr/bin/codesign >/dev/null
    echo "Added \"$name\" to your login keychain."
fi

echo "If macOS asks whether codesign may use the key, enter your Mac's password and choose Always Allow."
identity="$(security find-identity -p codesigning "$keychain" | awk -v name="\"$name\"" 'index($0, name) { id = $2 } END { print id }')"
cp /usr/bin/true "$work/test"
if ! codesign --force --keychain "$keychain" --sign "$identity" "$work/test"; then
    echo "codesign could not use the key. Run this again and choose Always Allow." >&2
    exit 1
fi
echo "Ready. ./build.sh signs with it from now on."
