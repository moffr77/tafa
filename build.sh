#!/bin/bash
# Build تعافى from a clean clone, with no arguments.
#
#   the web page goes into the APK's assets, gradle builds the wrapper, the APK
#   comes out in dist/. build.gradle reads the version from VERSION itself.
#
# Signing is optional: SIGNING_B64 (CI secret, JSON bundle) or KEYSTORE + KS_PASS
# + KEY_ALIAS signs it; without either the same APK comes out unsigned.
set -euo pipefail
cd "$(dirname "$0")"

V=$(tr -d ' \n\r\t' < VERSION)
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
[ -d "$SDK" ] || { echo "no Android SDK: set ANDROID_HOME" >&2; exit 1; }
BT=$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | tail -1); BT=${BT%/}
[ -n "${BT:-}" ] || { echo "no build-tools in $SDK" >&2; exit 1; }
command -v gradle >/dev/null 2>&1 || { echo "no gradle on PATH" >&2; exit 1; }

echo "[1/4] web page into the APK assets"
mkdir -p android/app/src/main/assets android/app/src/main/res/mipmap-xxxhdpi
cp index.html manifest.webmanifest sw.js icon-192.png icon-512.png android/app/src/main/assets/
cp icon-512.png android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png

echo "[2/4] gradle assembleRelease (version $V)"
gradle -p android assembleRelease --no-daemon -q

echo "[3/4] align"
rm -rf build dist && mkdir -p build dist
UNSIGNED=$(ls android/app/build/outputs/apk/release/*.apk | head -1)
"$BT/zipalign" -f -p 4 "$UNSIGNED" build/aligned.apk

echo "[4/4] sign"
APK="dist/tafa-$V.apk"
if [ -n "${SIGNING_B64:-}" ]; then
  case "$SIGNING_B64" in
    \{*) printf '%s' "$SIGNING_B64" > build/signing.bin ;;
    *) printf '%s' "$SIGNING_B64" | base64 -d > build/signing.bin ;;
  esac
  if python3 tools/read-signing.py build/signing.bin; then
    KS=build/ks.jks; KSPASS=file:build/kspass; KPASS=file:build/keypass; ALIAS=$(cat build/alias)
  elif [ -n "${KS_PASS:-}" ] && [ -n "${KEY_ALIAS:-}" ]; then
    mv build/signing.bin build/ks.jks
    KS=build/ks.jks; KSPASS="pass:${KS_PASS}"; KPASS="pass:${KEY_PASS:-$KS_PASS}"; ALIAS=${KEY_ALIAS}
  else
    echo "SIGNING_B64 holds a keystore but no password came with it: building unsigned" >&2
    KS=""
  fi
elif [ -n "${KEYSTORE:-}" ]; then
  KS=$KEYSTORE; KSPASS="pass:${KS_PASS:?set KS_PASS}"; KPASS="pass:${KEY_PASS:-$KS_PASS}"; ALIAS=${KEY_ALIAS:?set KEY_ALIAS}
else
  KS=""
fi

if [ -n "$KS" ]; then
  "$BT/apksigner" sign --ks "$KS" --ks-pass "$KSPASS" --key-pass "$KPASS" --ks-key-alias "$ALIAS" \
    --min-sdk-version 24 --v1-signing-enabled=true --v2-signing-enabled=true --v3-signing-enabled=true \
    --out "$APK" build/aligned.apk
  "$BT/apksigner" verify --print-certs "$APK" | head -3
else
  echo "no keystore in the environment: the same APK, unsigned"
  cp build/aligned.apk "$APK"
fi
ls -l "$APK"
sha256sum "$APK" | tee dist/SHA256SUMS
