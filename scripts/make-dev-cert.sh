#!/usr/bin/env bash
# Creates a self-signed code-signing identity ("Ledge Dev Local" by default) in the login keychain,
# so every rebuild of Ledge.app keeps the same designated requirement and macOS TCC grants persist.
#
# Idempotent: if the identity already exists, prints it and exits 0 without touching anything.
#
#   scripts/make-dev-cert.sh             create + import + trust (macOS keychain prompts, see below)
#   scripts/make-dev-cert.sh --dry-run   generate and validate the certificate in a temp dir only;
#                                        never touches any keychain or trust setting
#
# Environment:
#   LEDGE_SIGN_ID   identity (certificate common name), default "Ledge Dev Local"
#   LEDGE_KEYCHAIN  keychain file to import into, default ~/Library/Keychains/login.keychain-db
#
# Alternative to this script: Xcode > Settings > Accounts > add your Apple ID, then
# Manage Certificates > "+" > Apple Development (index decision D6); then use
# LEDGE_SIGN_ID="Apple Development: <you> (<TEAMID>)" with scripts/build-app.sh.
set -euo pipefail

IDENTITY="${LEDGE_SIGN_ID:-Ledge Dev Local}"
KEYCHAIN="${LEDGE_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
DRY_RUN=0

case "${1:-}" in
  "") ;;
  --dry-run) DRY_RUN=1 ;;
  -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "usage: $0 [--dry-run]" >&2; exit 64 ;;
esac

identity_exists() {
  security find-certificate -c "$IDENTITY" "$KEYCHAIN" >/dev/null 2>&1
}

show_identities() {
  echo
  echo "security find-identity -v -p codesigning:"
  security find-identity -v -p codesigning
}

if [ "$DRY_RUN" -eq 0 ] && identity_exists; then
  echo "Identity \"$IDENTITY\" already exists in $KEYCHAIN; nothing to do."
  show_identities
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ledge-cert.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
P12_PASS="$(openssl rand -hex 16)"
export P12_PASS

cat > "$WORK/openssl.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/openssl.cnf" \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# 3DES/SHA1 PBE: the PKCS#12 flavour `security import` can read (OpenSSL 3 defaults it rejects).
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$IDENTITY" -out "$WORK/ledge.p12" -passout env:P12_PASS \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1

# Self-check the certificate before anything could touch the keychain.
CERT_TEXT="$(openssl x509 -in "$WORK/cert.pem" -noout -subject -ext extendedKeyUsage,basicConstraints)"
echo "$CERT_TEXT" | grep -q "CN *= *$IDENTITY" || { echo "self-check failed: subject" >&2; exit 1; }
echo "$CERT_TEXT" | grep -q "Code Signing" || { echo "self-check failed: codeSigning EKU missing" >&2; exit 1; }
echo "$CERT_TEXT" | grep -q "CA:FALSE" || { echo "self-check failed: must not be a CA" >&2; exit 1; }
openssl pkcs12 -in "$WORK/ledge.p12" -passin env:P12_PASS -noout 2>/dev/null \
  || { echo "self-check failed: PKCS#12 unreadable" >&2; exit 1; }

if [ "$DRY_RUN" -eq 1 ]; then
  echo "dry-run: certificate \"$IDENTITY\" generated and validated (codeSigning EKU, CA:FALSE, PKCS#12 ok)."
  echo "dry-run: would run:"
  echo "  security import <p12> -k \"$KEYCHAIN\" -P <random> -T /usr/bin/codesign"
  echo "  security add-trusted-cert -r trustRoot -p codeSign -k \"$KEYCHAIN\" <cert.pem>"
  exit 0
fi

cat <<MSG

About to import "$IDENTITY" into $KEYCHAIN. macOS may show prompts. Do this:
  1. "codesign wants to access key ..." or keychain password prompt:
     enter your login password and click "Always Allow" (or "Allow").
  2. "You are making changes to the Certificate Trust Settings":
     enter your login password / use Touch ID and click "Update Settings".
Later, the first time scripts/build-app.sh signs with the key, if asked
"codesign wants to sign using key ...", click "Always Allow".

MSG

security import "$WORK/ledge.p12" -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign
# Trust for code signing only, in the user trust domain (no sudo, no system-wide trust).
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

show_identities
