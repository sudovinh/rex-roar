#!/bin/sh
# Checks that scripts/sign-app.sh refuses bad input before it touches a keychain, with
# a made-up certificate. The signing itself needs Apple's tools and runs only on release.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
OPENSSL=/usr/bin/openssl
FAILS=0

# A throwaway self-signed certificate in a .p12, valid for DAYS days.
p12() { # DAYS
  "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days "$1" -subj "/CN=Test Signing" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
  "$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -passout pass:secret \
    -out "$TMP/test.p12" 2>/dev/null
  base64 <"$TMP/test.p12" | tr -d '\n'
}
GOOD_P12=$(p12 400)
SOON_P12=$(p12 30)
P8_PEM=$(printf -- '-----BEGIN PRIVATE KEY-----\nMIGT\n-----END PRIVATE KEY-----\n')

expect() { # NAME WANT [ENV=VALUE...] -- ARGS...
  name=$1
  want=$2
  shift 2
  vars=""
  while [ "$1" != -- ]; do
    vars="$vars $1"
    shift
  done
  shift
  # shellcheck disable=SC2086 # vars is a list of NAME=VALUE words
  got=$(env -i PATH="$PATH" HOME="$TMP" $vars sh "$ROOT/scripts/sign-app.sh" "$@" 2>&1) && status=0 || status=$?
  if [ "$status" -ne 0 ] && printf '%s' "$got" | grep -qF -- "$want"; then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s\n     exit %s: %s\n' "$name" "$status" "$got"
    FAILS=$((FAILS + 1))
  fi
}

ALL="MACOS_CERT_PASSWORD=secret APPLE_TEAM_ID=TEAM123456 ASC_KEY_ID=KEY ASC_ISSUER_ID=ISSUER"
P8="ASC_KEY_P8=$(printf '%s' "$P8_PEM" | base64 | tr -d '\n')"

# shellcheck disable=SC2086
{
  expect "no app" "usage" --
  expect "missing secret" "MACOS_CERT_P12 is not set" -- app
  expect "p12 pasted raw" "MACOS_CERT_P12 is not a base64 .p12" MACOS_CERT_P12=notbase64! $ALL "$P8" -- app
  expect "wrong p12 password" "MACOS_CERT_P12 is not a base64 .p12" MACOS_CERT_P12="$GOOD_P12" \
    MACOS_CERT_PASSWORD=wrong APPLE_TEAM_ID=T ASC_KEY_ID=K ASC_ISSUER_ID=I "$P8" -- app
  expect "p8 pasted raw" "ASC_KEY_P8 is not a base64 .p8" MACOS_CERT_P12="$GOOD_P12" $ALL \
    ASC_KEY_P8=-----BEGIN -- app
  expect "warns when the certificate is near expiry" "::warning::" MACOS_CERT_P12="$SOON_P12" $ALL \
    ASC_KEY_P8=-----BEGIN -- app
}

[ "$FAILS" -eq 0 ] && echo "all passed" || { echo "$FAILS failed"; exit 1; }
