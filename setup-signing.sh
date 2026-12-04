#!/bin/bash
# Kadraj için kalıcı, kendinden imzalı bir kod imzalama sertifikası oluşturur (bir kez çalıştırılır).
# Sertifika ayrı bir anahtarlık dosyasında tutulur; giriş anahtarlığınıza ve
# güven ayarlarınıza dokunulmaz. Böylece her derleme aynı kimlikle imzalanır ve
# macOS ekran kaydı iznini tekrar sormaz.
set -euo pipefail
cd "$(dirname "$0")"

DIR=".signing"
KEYCHAIN="$PWD/$DIR/kadraj.keychain-db"
NAME="Kadraj Local Signing"

if [ -f "$KEYCHAIN" ]; then
    echo "İmzalama kimliği zaten var: $KEYCHAIN"
    exit 0
fi

mkdir -p "$DIR"
chmod 700 "$DIR"
KC_PASS="$(/usr/bin/openssl rand -hex 16)"
P12_PASS="$(/usr/bin/openssl rand -hex 16)"
printf '%s' "$KC_PASS" > "$DIR/keychain-password"
chmod 600 "$DIR/keychain-password"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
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
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/id.p12" -passout "pass:$P12_PASS" 2>/dev/null

security create-keychain -p "$KC_PASS" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"   # otomatik kilitlenmeyi kapat
security unlock-keychain -p "$KC_PASS" "$KEYCHAIN"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$KC_PASS" "$KEYCHAIN" >/dev/null || true

echo "İmzalama kimliği oluşturuldu: $NAME"
