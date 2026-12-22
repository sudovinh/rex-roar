#!/bin/sh
# Sign APP with the Developer ID, notarize it and staple the ticket. The Release workflow
# runs it after the build, so no build step sees the secrets. It reads them from:
#   MACOS_CERT_P12 (base64), MACOS_CERT_PASSWORD, APPLE_TEAM_ID,
#   ASC_KEY_P8 (base64), ASC_KEY_ID, ASC_ISSUER_ID.
# Secrets are never printed. They go into files in a private folder and a throwaway
# keychain, both removed on exit. The p12 password is passed as an argument to
# `security import`, which can't read it from a file: fine on a single-use runner, not
# on a shared machine.
set -eu
APP=${1:?usage: sign-app.sh "path/to/Rex Roar.app"}
for name in MACOS_CERT_P12 MACOS_CERT_PASSWORD APPLE_TEAM_ID ASC_KEY_P8 ASC_KEY_ID ASC_ISSUER_ID; do
  [ -n "$(printenv "$name" || true)" ] || { echo "sign-app: $name is not set" >&2; exit 1; }
done
# The system openssl (LibreSSL on macOS) reads the p12 that `security` reads.
OPENSSL=/usr/bin/openssl
fail() {
  echo "sign-app: $*" >&2
  exit 1
}

umask 077
WORK=$(mktemp -d)
KEYCHAIN="$WORK/signing.keychain-db"
OLD_KEYCHAINS=""
cleanup() {
  if [ -n "$OLD_KEYCHAINS" ]; then
    # shellcheck disable=SC2086 # one path per word, as security printed them
    security list-keychains -d user -s $OLD_KEYCHAINS 2>/dev/null || true
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Check the inputs before touching a keychain, so a pasted PEM or a wrong password
# fails with a clear message.
printf '%s' "$MACOS_CERT_P12" | base64 --decode >"$WORK/cert.p12" 2>/dev/null || true
"$OPENSSL" pkcs12 -in "$WORK/cert.p12" -clcerts -nokeys -passin env:MACOS_CERT_PASSWORD 2>/dev/null |
  "$OPENSSL" x509 -out "$WORK/cert.pem" 2>/dev/null ||
  fail "MACOS_CERT_P12 is not a base64 .p12 that MACOS_CERT_PASSWORD opens"
END=$("$OPENSSL" x509 -in "$WORK/cert.pem" -noout -enddate | cut -d= -f2)
"$OPENSSL" x509 -in "$WORK/cert.pem" -noout -checkend 0 >/dev/null ||
  fail "the Developer ID certificate expired on $END. Renew it and update the MACOS_CERT_* secrets"
if ! "$OPENSSL" x509 -in "$WORK/cert.pem" -noout -checkend 5184000 >/dev/null; then
  echo "::warning::The Developer ID certificate expires on $END. Renew it and update the MACOS_CERT_* secrets."
fi
echo "sign-app: certificate valid until $END"

printf '%s' "$ASC_KEY_P8" | base64 --decode >"$WORK/key.p8" 2>/dev/null || true
grep -q 'BEGIN PRIVATE KEY' "$WORK/key.p8" || fail "ASC_KEY_P8 is not a base64 .p8 key"

# A keychain only this run knows the password to, holding only the Developer ID.
OLD_KEYCHAINS=$(security list-keychains -d user | tr -d '"')
KEYCHAIN_PASSWORD=$("$OPENSSL" rand -hex 32)
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 1800 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$WORK/cert.p12" -k "$KEYCHAIN" -f pkcs12 -P "$MACOS_CERT_PASSWORD" -T /usr/bin/codesign >/dev/null
rm -f "$WORK/cert.p12"
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
# shellcheck disable=SC2086
security list-keychains -d user -s "$KEYCHAIN" $OLD_KEYCHAINS

# Sign only with the identity of our own team, found by its hash.
IDENTITY=$(security find-identity -v -p codesigning "$KEYCHAIN" |
  awk -v team="($APPLE_TEAM_ID)\"" '/Developer ID Application/ && index($0, team) { print $2; exit }')
[ -n "$IDENTITY" ] || fail "no valid Developer ID Application identity for team $APPLE_TEAM_ID (certificate ends $END)"

# Hardened runtime, no entitlements: the app needs none of the exceptions.
codesign --force --options runtime --timestamp --keychain "$KEYCHAIN" --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
codesign -dv "$APP" 2>&1 | grep -qx "TeamIdentifier=$APPLE_TEAM_ID" ||
  fail "the signature is not from the expected team"

ditto -c -k --keepParent "$APP" "$WORK/notarize.zip"
# A failed or timed-out submit still writes its id, so let it through and gate on the
# status below, where the log can be fetched.
xcrun notarytool submit "$WORK/notarize.zip" --key "$WORK/key.p8" --key-id "$ASC_KEY_ID" \
  --issuer "$ASC_ISSUER_ID" --wait --timeout 30m --output-format json >"$WORK/result.json" || true
STATUS=$(plutil -extract status raw -o - "$WORK/result.json" 2>/dev/null || echo "no result")
if [ "$STATUS" != Accepted ]; then
  ID=$(plutil -extract id raw -o - "$WORK/result.json" 2>/dev/null || true)
  echo "sign-app: notarization says ${STATUS} (submission ${ID:-unknown})" >&2
  [ -z "$ID" ] || xcrun notarytool log "$ID" --key "$WORK/key.p8" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" >&2 || true
  exit 1
fi

xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"
