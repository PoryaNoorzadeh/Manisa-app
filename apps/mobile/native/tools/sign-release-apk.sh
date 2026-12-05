#!/usr/bin/env bash
set -euo pipefail

apk="${1:?Pass the APK to sign}"
apksigner="${2:?Pass the Android SDK apksigner executable}"
test -f "$apk"
test -x "$apksigner"

: "${MANISA_ANDROID_KEYSTORE_B64:?Missing release keystore}"
: "${MANISA_ANDROID_STORE_PASSWORD:?Missing release keystore password}"
: "${MANISA_ANDROID_KEY_ALIAS:?Missing release key alias}"
: "${MANISA_ANDROID_KEY_PASSWORD:?Missing release key password}"
: "${MANISA_ANDROID_SIGNER_SHA256:?Missing pinned release certificate SHA-256}"

expected="${MANISA_ANDROID_SIGNER_SHA256,,}"
expected="${expected//:/}"
if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
  echo 'The pinned Android certificate SHA-256 is invalid.' >&2
  exit 1
fi

umask 077
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
printf '%s' "$MANISA_ANDROID_KEYSTORE_B64" | base64 --decode > "$work/release.keystore"
unset MANISA_ANDROID_KEYSTORE_B64

"$apksigner" sign \
  --ks "$work/release.keystore" \
  --ks-key-alias "$MANISA_ANDROID_KEY_ALIAS" \
  --ks-pass env:MANISA_ANDROID_STORE_PASSWORD \
  --key-pass env:MANISA_ANDROID_KEY_PASSWORD \
  --out "$work/signed.apk" "$apk" >&2

report="$("$apksigner" verify --print-certs "$work/signed.apk")"
mapfile -t signers < <(sed -nE 's/^Signer #[0-9]+ certificate SHA-256 digest: ([[:xdigit:]]+)$/\1/p' <<< "$report")
if (( ${#signers[@]} != 1 )) || [[ "${signers[0],,}" != "$expected" ]]; then
  echo 'The APK signer does not match the pinned Manisa release certificate.' >&2
  exit 1
fi

mv -- "$work/signed.apk" "$apk"
printf '%s\n' "$expected"
