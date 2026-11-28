#!/usr/bin/env bash
# Builds the Mac App Store edition: dist/Partita.app (sandboxed, -DAPP_STORE) signed with Apple Distribution, and
# dist/Partita-<version>.pkg signed with Mac Installer Distribution, ready for Transporter. FOR THE APP'S OWNER: it uses
# your signing identities, so it is never run for real by the development tooling.
#
#   TEAM_ID=ABCDE12345 \
#   APPLE_DISTRIBUTION="Apple Distribution: Your Name (ABCDE12345)" \
#   MAC_INSTALLER_DISTRIBUTION="3rd Party Mac Developer Installer: Your Name (ABCDE12345)" \
#   PROVISIONING_PROFILE=~/Downloads/Partita_Mac_App_Store.provisionprofile \
#   scripts/package-mas.sh
#
# Required environment:
#   TEAM_ID                      your 10-character Apple team id
#   APPLE_DISTRIBUTION           app signing identity name (see `security find-identity -v -p codesigning`)
#   MAC_INSTALLER_DISTRIBUTION   installer signing identity name
#   PROVISIONING_PROFILE         path to the Mac App Store provisioning profile for BUNDLE_ID (never commit it)
# Optional (has a default):
#   BUNDLE_ID                    default com.thtsolution.partita; must match the provisioning profile
#   ARCHS                        default "arm64 x86_64" (needs vendor built for both: scripts/build-deps.sh)
#   NON_EXEMPT_ENCRYPTION        ITSAppUsesNonExemptEncryption, default false (standard TLS only; confirm it yourself
#                                when you answer export compliance in App Store Connect)
#   ICON_PNG                     see scripts/package.sh
# Optional:
#   DRY_RUN=1   print every command without running it (missing variables are shown as <NAME>)
#   ADHOC=1     local sandbox test: build the same app but sign it ad-hoc with only scripts/Partita-MAS.entitlements;
#               needs none of the variables above and makes no .pkg. The data-protection Keychain does not work in
#               such a build (-34018); everything else does.
# No credential is read or stored by this script; the provisioning profile is only decoded to check its app id.
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN="${DRY_RUN:-}"
ADHOC="${ADHOC:-}"
BUNDLE_ID="${BUNDLE_ID:-com.thtsolution.partita}"
ARCHS="${ARCHS:-arm64 x86_64}"
NON_EXEMPT_ENCRYPTION="${NON_EXEMPT_ENCRYPTION:-false}"
# Old ids (the first placeholder default, and the pre-rename bundle id): refused so they are never signed.
REFUSED_IDS=("dev.kafkamanager.app" "com.thtsolution.kafkamanager")
APP="dist/Partita.app"
BASE_ENTITLEMENTS="scripts/Partita-MAS.entitlements"
# A separate build directory, so switching between this and the Developer ID build never mixes their objects.
SCRATCH=".build/app-store"
source scripts/lib/app-bundle.sh
PKG="dist/Partita-$VERSION.pkg"
ENTITLEMENTS="$WORK/Partita-MAS.entitlements"

case "$NON_EXEMPT_ENCRYPTION" in
  true|false) ;;
  *) echo "NON_EXEMPT_ENCRYPTION must be true or false" >&2; exit 2 ;;
esac
for refused in "${REFUSED_IDS[@]}"; do
  [[ "$BUNDLE_ID" != "$refused" ]] || { echo "BUNDLE_ID $refused is an old id and must not be signed: use com.thtsolution.partita or your own reverse-DNS id" >&2; exit 2; }
done

if [[ -z "$ADHOC" ]]; then
  missing=()
  for name in TEAM_ID APPLE_DISTRIBUTION MAC_INSTALLER_DISTRIBUTION PROVISIONING_PROFILE; do
    [[ -n "${!name:-}" ]] || missing+=("$name")
  done
  if ((${#missing[@]})); then
    if [[ -z "$DRY_RUN" ]]; then
      echo "refusing to run: set ${missing[*]} (see the header of this script)" >&2
      exit 2
    fi
    for name in "${missing[@]}"; do export "$name=<$name>"; done
  fi
  if [[ -z "$DRY_RUN" ]]; then
    [[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "TEAM_ID must be the 10-character team id (letters and digits)" >&2; exit 2; }
    [[ -f "$PROVISIONING_PROFILE" ]] || { echo "PROVISIONING_PROFILE not found: $PROVISIONING_PROFILE" >&2; exit 2; }
  fi
fi

run() {
  echo "+ $*"
  [[ -n "$DRY_RUN" ]] || "$@"
}

[[ -n "$DRY_RUN" || -f vendor/install/lib/librdkafka.a ]] || { echo "vendor/ is missing: run 'scripts/dev.sh deps' first (the app needs the live Kafka client)" >&2; exit 1; }

if [[ -z "$ADHOC" ]]; then
  echo "== 1. check the provisioning profile (app id $TEAM_ID.$BUNDLE_ID)"
  run security cms -D -i "$PROVISIONING_PROFILE" -o "$WORK/profile.plist"
  if [[ -z "$DRY_RUN" ]]; then
    profile_app_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$WORK/profile.plist" 2>/dev/null || true)"
    profile_team="$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$WORK/profile.plist" 2>/dev/null || true)"
    [[ "$profile_app_id" == "$TEAM_ID.$BUNDLE_ID" ]] || { echo "the profile is for app id '$profile_app_id', not '$TEAM_ID.$BUNDLE_ID'" >&2; exit 2; }
    [[ "$profile_team" == "$TEAM_ID" ]] || { echo "the profile belongs to team '$profile_team', not '$TEAM_ID'" >&2; exit 2; }
  fi
fi

echo "== 2. build (App Store edition)"
build_release --scratch-path "$SCRATCH" -Xswiftc -DAPP_STORE
assemble_app "<key>ITSAppUsesNonExemptEncryption</key><$NON_EXEMPT_ENCRYPTION/>"

if [[ -n "$ADHOC" ]]; then
  echo "== 3. ad-hoc codesign for a local sandbox test (entitlements $BASE_ENTITLEMENTS)"
  run codesign --force --options runtime --entitlements "$BASE_ENTITLEMENTS" --sign - "$APP"
  run codesign --verify --strict --deep --verbose=2 "$APP"
  run codesign -d --entitlements - "$APP"
  echo "done: $APP (ad-hoc, not for upload)"
  exit 0
fi

echo "== 3. embed the provisioning profile"
run cp "$PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
# A profile downloaded with a browser is quarantined, and App Store Connect rejects any quarantined file (ITMS-91109).
run xattr -cr "$APP"
echo "== 4. entitlements with the team's app id"
run cp "$BASE_ENTITLEMENTS" "$ENTITLEMENTS"
run /usr/libexec/PlistBuddy \
  -c "Add :com.apple.application-identifier string $TEAM_ID.$BUNDLE_ID" \
  -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
  "$ENTITLEMENTS"
run plutil -lint "$ENTITLEMENTS"
echo "== 5. sign the app (Apple Distribution, hardened runtime, secure timestamp)"
run codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$APPLE_DISTRIBUTION" "$APP"
run codesign --verify --strict --deep --verbose=2 "$APP"
echo "== 6. signed installer package"
run rm -f "$PKG"
run productbuild --component "$APP" /Applications --sign "$MAC_INSTALLER_DISTRIBUTION" "$PKG"
run pkgutil --check-signature "$PKG"
echo "done: $PKG (upload it with Transporter)"
