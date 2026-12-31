#!/bin/sh
# Build the current Best Face branch in Release and install it on Joseph's iPhone Duo.
# Release, not Debug: a Debug build makes a face swap take seconds instead of a fraction of one.
# devicectl uses the cable when it is plugged in, or the network when that
# pairing is the connection it has. No passwords or keys are stored here.
set -eu

ROOT="${BESTFACE_ROOT:-$HOME/Developer/group-photo-fixer}"
UDID="${BESTFACE_UDID:-00008160-000D44E61ED0000A}"
DERIVED="$ROOT/build/device-derived"
APP="$DERIVED/Build/Products/Release-iphoneos/BestFace.app"

cd "$ROOT"

if git diff --quiet && git diff --cached --quiet; then
  git -c credential.helper='!gh auth git-credential' pull --ff-only
else
  echo "Working tree has local changes. Building those, without pulling."
fi

if [ -f "$HOME/.appstoreconnect/config.env" ]; then
  set -a
  # shellcheck disable=SC1090
  . "$HOME/.appstoreconnect/config.env"
  set +a
fi

set -- \
  -project BestFace.xcodeproj \
  -scheme BestFace \
  -configuration Release \
  -destination generic/platform=iOS \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=ADSEU43WVG \
  CODE_SIGN_STYLE=Automatic

if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
  set -- "$@" \
    -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
fi

xcodebuild "$@" build

xcrun devicectl device install app --device "$UDID" "$APP" --timeout 180

if xcrun devicectl device process launch --device "$UDID" com.photojoseph.bestface --timeout 45; then
  echo "Best Face is installed and open."
else
  echo "Best Face is installed. The phone did not open it. Unlock the phone and tap Best Face. If it says the developer is not trusted, open Settings, General, VPN & Device Management, trust the developer, and tap the app again."
fi
