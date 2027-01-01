#!/bin/bash
set -euo pipefail

VERSION="1.0.29.10"
APP_NAME="lara"
IPA_NAME="lara_v${VERSION}.ipa"
APP_GROUP="group.com.roooot.lara"

rm -rf build/
mkdir -p build

echo "Building ${APP_NAME} ${VERSION}..."

xcodebuild \
  -project lara.xcodeproj \
  -scheme lara \
  -configuration Debug \
  -sdk iphoneos \
  -arch arm64e \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="Config/lara.entitlements" \
  archive \
  -archivePath "$PWD/build/lara.xcarchive" 2>&1 | tee "$PWD/build/xcodebuild.log"

APP_PATH="$PWD/build/lara.xcarchive/Products/Applications/lara.app"
if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: Missing app at $APP_PATH" >&2
  exit 1
fi

rm -rf "$PWD/build/Payload"
mkdir -p "$PWD/build/Payload"
cp -R "$APP_PATH" "$PWD/build/Payload/"
plutil -replace UIFileSharingEnabled -bool YES "$PWD/build/Payload/lara.app/Info.plist"

codesign --force --sign - \
  --entitlements "$PWD/Config/lara.entitlements" \
  "$PWD/build/Payload/lara.app/lara"

IPA_PATH="$PWD/build/${IPA_NAME}"
(cd "$PWD/build" && /usr/bin/zip -qry "$IPA_NAME" Payload)

# Verify the entitlement embedded in the executable shipped inside the final IPA.
VERIFY_DIR="$PWD/build/ipa-entitlement-check"
ENTITLEMENTS_PATH="$PWD/build/ipa-entitlements.plist"
rm -rf "$VERIFY_DIR"
mkdir -p "$VERIFY_DIR"
/usr/bin/unzip -q "$IPA_PATH" -d "$VERIFY_DIR"
APP_BINARY="$VERIFY_DIR/Payload/lara.app/lara"
CODESIGN_LOG_PATH="$PWD/build/codesign-entitlements.log"
if ! codesign -d --entitlements :- "$APP_BINARY" > "$ENTITLEMENTS_PATH" 2> "$CODESIGN_LOG_PATH"; then
  echo "ERROR: Apple codesign could not extract entitlements from the final IPA" >&2
  cat "$CODESIGN_LOG_PATH" >&2
  exit 1
fi
if [ ! -s "$ENTITLEMENTS_PATH" ]; then
  echo "ERROR: Apple codesign returned empty entitlements for the final IPA" >&2
  cat "$CODESIGN_LOG_PATH" >&2
  exit 1
fi
plutil -lint "$ENTITLEMENTS_PATH"
if APP_GROUPS=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups' "$ENTITLEMENTS_PATH" 2>/dev/null) && \
  printf '%s\n' "$APP_GROUPS" | grep -Fxq "$APP_GROUP"; then
  echo "Verified App Group: $APP_GROUP"
else
  echo "INFO: final IPA does not include optional App Group $APP_GROUP; continuing."
fi

echo "Build successful: build/${IPA_NAME}"
