#!/bin/bash
# One-time: a local code-signing identity, so macOS keeps Hover's Accessibility, Screen
# Recording and Microphone grants across rebuilds (it ties them to the signing certificate;
# an ad-hoc signature changes with every build). The identity lives in its own keychain,
# ~/Library/Keychains/holodive-signing.keychain-db, unlocked with a random password kept in
# .signing/keychain.pass (git-ignored). codesign only finds identities in keychains on the
# user's search list, so that keychain is appended to it (the existing ones stay first).
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="HoloDive Local Signing"
KC="$HOME/Library/Keychains/holodive-signing.keychain-db"
mkdir -p .signing && chmod 700 .signing
add_to_search_list() {
  local current; current=$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')
  echo "$current" | grep -qx "$KC" || security list-keychains -d user -s $current "$KC"
}
if [ -f "$KC" ] && security find-certificate -c "$NAME" "$KC" >/dev/null 2>&1; then add_to_search_list; echo "exists: $KC"; exit 0; fi
umask 077
[ -f .signing/keychain.pass ] || openssl rand -hex 24 > .signing/keychain.pass
PASS=$(cat .signing/keychain.pass)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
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
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
P12PASS=$(openssl rand -hex 12)
# macOS's `security import` reads only the old PKCS#12 algorithms (SHA1-3DES, SHA1 MAC): OpenSSL 3 and later write
# AES and a SHA-256 MAC by default ("MAC verification failed"), so ask for the old ones; macOS's own openssl (LibreSSL)
# writes them anyway.
openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/id.p12" -passout "pass:$P12PASS" -name "$NAME" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout "pass:$P12PASS" -name "$NAME"
[ -f "$KC" ] || security create-keychain -p "$PASS" "$KC"
security set-keychain-settings "$KC"          # no auto-lock
security unlock-keychain -p "$PASS" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$P12PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KC" >/dev/null
add_to_search_list
echo "created: $NAME in $KC"
