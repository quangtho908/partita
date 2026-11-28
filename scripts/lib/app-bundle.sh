# Shared by scripts/package.sh (Developer ID) and scripts/package-mas.sh (Mac App Store): builds the release binary and
# assembles an unsigned dist/Partita.app. Sourced from the repo root, not run.
# The caller sets BUNDLE_ID, ARCHS and APP; ICON_PNG is optional. With DRY_RUN set, both functions only print.

VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
PRIVACY_MANIFEST="resources/PrivacyInfo.xcprivacy"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# build_release [extra swift build arguments...]: sets BIN_DIR and BINARY.
build_release() {
  local arch_flags=() arch
  for arch in $ARCHS; do arch_flags+=(--arch "$arch"); done
  echo "==> swift build -c release ($ARCHS) $*"
  if [[ -n "${DRY_RUN:-}" ]]; then
    echo "+ swift build -c release --manifest-cache none ${arch_flags[*]} $*"
    BIN_DIR="<bin path>"; BINARY="$BIN_DIR/Partita"
    return
  fi
  swift build -c release --manifest-cache none "${arch_flags[@]}" "$@"
  BIN_DIR="$(swift build -c release --manifest-cache none "${arch_flags[@]}" "$@" --show-bin-path)"
  BINARY="$BIN_DIR/Partita"
  [[ -x "$BINARY" ]] || { echo "missing $BINARY" >&2; exit 1; }
}

# assemble_app [extra Info.plist XML]: binary, Info.plist, icon, licenses and privacy manifest into $APP.
assemble_app() {
  local extra_plist="${1:-}"
  echo "==> assembling $APP (version $VERSION, build $BUILD, id $BUNDLE_ID)"
  if [[ -n "${DRY_RUN:-}" ]]; then
    echo "+ (assemble $APP: $BINARY, Info.plist${extra_plist:+ + $extra_plist}, AppIcon.icns, LICENSE, THIRD_PARTY_NOTICES.txt, $PRIVACY_MANIFEST)"
    return
  fi
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BINARY" "$APP/Contents/MacOS/Partita"
  printf 'APPL????' > "$APP/Contents/PkgInfo"

  # SwiftPM resource bundles (none today) would sit next to the binary; copy them if a target ever adds one.
  local bundle
  for bundle in "$BIN_DIR"/*.bundle; do
    [[ -e "$bundle" ]] && cp -R "$bundle" "$APP/Contents/Resources/"
  done

  # License texts ship with the binary: the app is MIT, and librdkafka (BSD-2) + OpenSSL (Apache-2.0) are statically linked.
  cp LICENSE THIRD_PARTY_NOTICES.txt "$APP/Contents/Resources/"
  plutil -lint "$PRIVACY_MANIFEST"
  cp "$PRIVACY_MANIFEST" "$APP/Contents/Resources/"

  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>Partita</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Partita</string>
  <key>CFBundleDisplayName</key><string>Partita</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 THT Solution</string>
${extra_plist:+  $extra_plist
}</dict>
</plist>
PLIST
  plutil -lint "$APP/Contents/Info.plist"

  echo "==> icon"
  cp "${ICON_PNG:-resources/AppIcon-1024.png}" "$WORK/icon.png"
  local iconset="$WORK/AppIcon.iconset" size
  mkdir "$iconset"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$WORK/icon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$WORK/icon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$iconset" -o "$APP/Contents/Resources/AppIcon.icns"

  # cp keeps extended attributes, e.g. com.apple.quarantine on a downloaded icon; signed bundles must carry none.
  xattr -cr "$APP"
}
