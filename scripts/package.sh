#!/usr/bin/env bash
# Builds the release binary and assembles dist/Partita.app, ad-hoc signed with the hardened runtime.
#   scripts/package.sh
# Environment (all optional):
#   BUNDLE_ID   CFBundleIdentifier. Default com.thtsolution.partita (the registered App ID).
#   ICON_PNG    1024x1024 PNG for the app icon. Default: resources/AppIcon-1024.png.
#   ARCHS       "arm64" (default) or "arm64 x86_64" for a universal binary (needs vendor built for both: scripts/build-deps.sh).
# The version comes from the VERSION file; the build number is the number of commits on the current branch.
# An ad-hoc signature is NOT accepted by Gatekeeper on other Macs; real distribution is scripts/sign-and-notarize.sh.
# The Mac App Store build is scripts/package-mas.sh; both share scripts/lib/app-bundle.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="${BUNDLE_ID:-com.thtsolution.partita}"
ARCHS="${ARCHS:-arm64}"
APP="dist/Partita.app"
ENTITLEMENTS="scripts/Partita.entitlements"
DRY_RUN=""   # this script always builds; only package-mas.sh has a dry run
source scripts/lib/app-bundle.sh

[[ -f vendor/install/lib/librdkafka.a ]] || { echo "vendor/ is missing: run 'scripts/dev.sh deps' first (the app needs the live Kafka client)" >&2; exit 1; }

build_release
assemble_app

echo "==> ad-hoc codesign (hardened runtime, entitlements $ENTITLEMENTS)"
codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign - "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"
codesign -d --entitlements - --verbose=2 "$APP" 2>&1 | grep -E "flags|Identifier|Signature|Authority|TeamIdentifier" || true
echo "==> spctl (an ad-hoc signature is expected to be REJECTED)"
spctl -a -t exec -vv "$APP" 2>&1 || true
echo "==> binary"
lipo -info "$APP/Contents/MacOS/Partita"
echo "done: $APP"
