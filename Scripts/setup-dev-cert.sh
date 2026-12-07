#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${LOCKIT_SIGN_IDENTITY:-LockIt Local Signing}"
KEYCHAIN_PATH="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$KEYCHAIN_PATH" 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
    echo "==> Code signing identity '$CERT_NAME' already exists and is valid in login Keychain."
    echo "    Run: ./Scripts/build-app.sh --install"
    exit 0
fi

OPENSSL_BIN="/usr/bin/openssl"
if [[ ! -x "$OPENSSL_BIN" ]]; then
    OPENSSL_BIN="$(command -v openssl)"
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/lockit-cert.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

CNF_FILE="$TMP_DIR/codesign.cnf"
KEY_FILE="$TMP_DIR/key.pem"
CRT_FILE="$TMP_DIR/cert.pem"
P12_FILE="$TMP_DIR/cert.p12"
P12_PASS="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24 || true)"
if [[ -z "$P12_PASS" ]]; then
    P12_PASS="LockItLocalDevCert2026"
fi

cat > "$CNF_FILE" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
x509_extensions    = v3_codesign
prompt             = no

[ req_distinguished_name ]
CN = $CERT_NAME
O  = LockIt Local Development

[ v3_codesign ]
basicConstraints       = critical,CA:false
keyUsage               = critical,digitalSignature
extendedKeyUsage       = critical,codeSigning
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid,issuer
EOF

echo "==> Generating local self-signed Code Signing certificate '$CERT_NAME'..."
"$OPENSSL_BIN" req -x509 -newkey rsa:2048 -nodes \
    -days 3650 \
    -keyout "$KEY_FILE" \
    -out "$CRT_FILE" \
    -config "$CNF_FILE" \
    -extensions v3_codesign 2>/dev/null

"$OPENSSL_BIN" pkcs12 -export \
    -inkey "$KEY_FILE" \
    -in "$CRT_FILE" \
    -out "$P12_FILE" \
    -passout "pass:$P12_PASS" \
    -name "$CERT_NAME" 2>/dev/null

echo "==> Importing identity into login Keychain ($KEYCHAIN_PATH)..."
security import "$P12_FILE" \
    -k "$KEYCHAIN_PATH" \
    -P "$P12_PASS" \
    -T /usr/bin/codesign \
    -T /usr/bin/security >/dev/null

echo "==> Setting Code Signing trust for '$CERT_NAME'..."
if security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN_PATH" "$CRT_FILE" 2>/dev/null; then
    echo "==> Trusted '$CERT_NAME' for Code Signing."
else
    echo ""
    echo "NOTE: macOS requires interactive Keychain confirmation to trust a new Code Signing certificate."
    echo "Complete this one-time 15-second step in Keychain Access:"
    echo "  1. Open 'Keychain Access' -> select 'login' (left sidebar) -> 'Certificates' tab."
    echo "  2. Double-click '$CERT_NAME' -> expand 'Trust'."
    echo "  3. Set 'Code Signing' to 'Always Trust' and close the window (confirm with Touch ID/password)."
    echo ""
fi

if security find-identity -v -p codesigning "$KEYCHAIN_PATH" 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
    echo "==> Ready! Rebuild with persistent TCC Accessibility:"
    echo "    ./Scripts/build-app.sh --install"
else
    echo "==> Certificate imported. Once marked 'Always Trust' for Code Signing, verify with:"
    echo "    security find-identity -v -p codesigning"
    echo "    ./Scripts/build-app.sh --install"
fi
