#!/usr/bin/env bash
# Prepares the Android host project for a Shorebird Play release or patch.
# A patch must be built from exactly the same native project as its release,
# so both modes run this one script (same steps as the Live Build Play bundle).
set -euo pipefail

flutter create --platforms=android --org "$ANDROID_ORG" --project-name askodox .
bash tool/apply_android_askodox_branding.sh
bash tool/apply_android_live_device_bridge.sh
if [ "${INCLUDE_SCREEN_GUIDE:-false}" = "true" ]; then bash tool/apply_android_screen_guide.sh; fi
if [ "${INCLUDE_PAYMENT_ALERTS:-true}" = "true" ]; then bash tool/apply_android_payment_alerts.sh; fi

bash tool/pub_get.sh
flutter gen-l10n
python3 tool/firebase_android_config.py write --require

if [ -z "${KEYSTORE_B64:-}" ] || [ -z "${KEYSTORE_PASSWORD:-}" ] || [ -z "${KEY_ALIAS:-}" ] || [ -z "${KEY_PASSWORD:-}" ]; then
  echo 'Release signing secrets (ANDROID_KEYSTORE_*) are missing: a Play release is never built without the release key.' >&2
  exit 1
fi
echo "$KEYSTORE_B64" | base64 --decode > android/app/askodox-release.jks
cat > android/key.properties <<KEYS
storePassword=$KEYSTORE_PASSWORD
keyPassword=$KEY_PASSWORD
keyAlias=$KEY_ALIAS
storeFile=askodox-release.jks
KEYS
grep -q 'signingConfigs.getByName("release")' android/app/build.gradle.kts
if grep -q 'signingConfigs.getByName("debug")' android/app/build.gradle.kts; then
  echo 'release build must never use the debug signing config' >&2; exit 1
fi

# Play-installed apps update through Play (and Shorebird patches), never the GitHub updater.
python3 tool/play_manifest_strip.py android/app/src/main/AndroidManifest.xml
