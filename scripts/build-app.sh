#!/usr/bin/env bash
# Builds Iterum.app into ./dist
#   scripts/build-app.sh                     build for this Mac, ad-hoc signed
#   scripts/build-app.sh --install           also copies to /Applications and links the CLI
#   scripts/build-app.sh --universal         Apple silicon + Intel in one binary
#   scripts/build-app.sh --sign IDENTITY     sign with a certificate ("Developer ID Application: …");
#                                            implies --hardened and a secure timestamp
#   scripts/build-app.sh --hardened          hardened runtime + entitlements (what notarization requires)
# Releases go through scripts/release.sh, which calls this with --universal --sign.
# Finish (Glass by default, or Solid) and appearance are switched live in Settings → Appearance.
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=0; UNIVERSAL=0; HARDENED=0; IDENTITY="-"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --install) INSTALL=1; shift ;;
    --universal) UNIVERSAL=1; shift ;;
    --hardened) HARDENED=1; shift ;;
    --sign) IDENTITY="${2:?--sign needs an identity}"; HARDENED=1; shift 2 ;;
    *) echo "unknown option $1"; exit 1 ;;
  esac
done

VERSION="0.8.0"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
CONFIG="release"
APP="dist/Iterum.app"; BUNDLE_ID="dev.thekeenest.iterum"; NAME="Iterum"
ICON="Resources/AppIcon.icns"; PNG="docs/assets/icon.png"
ENTITLEMENTS="Resources/Iterum.entitlements"

mkdir -p dist
if [[ "$UNIVERSAL" == 1 ]]; then
  # SwiftPM's multi-arch build needs full Xcode; building each slice and merging works with the
  # Command Line Tools alone.
  for arch in arm64 x86_64; do
    echo "▸ Building ($CONFIG, $arch)…"
    swift build -c "$CONFIG" --triple "$arch-apple-macosx26.0" --product IterumApp
    swift build -c "$CONFIG" --triple "$arch-apple-macosx26.0" --product iterum
  done
  BIN="dist/universal"; mkdir -p "$BIN"
  for p in IterumApp iterum; do
    lipo -create -output "$BIN/$p" ".build/arm64-apple-macosx/$CONFIG/$p" ".build/x86_64-apple-macosx/$CONFIG/$p"
  done
else
  echo "▸ Building ($CONFIG)…"
  swift build -c "$CONFIG" --product IterumApp
  swift build -c "$CONFIG" --product iterum
  BIN="$(swift build -c "$CONFIG" --show-bin-path)"
fi

echo "▸ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/IterumApp" "$APP/Contents/MacOS/Iterum"
cp "$BIN/iterum" "$APP/Contents/Helpers/iterum"

if [ ! -f "$ICON" ]; then
  echo "▸ Rendering the icon"
  ICONTMP="$(mktemp -d)"
  swift scripts/make-icon.swift "$ICONTMP" >/dev/null
  SET="$ICONTMP/AppIcon.iconset"; mkdir -p "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ICONTMP/icon-1024.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2)); sips -z $d $d "$ICONTMP/icon-1024.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o "$ICON"
  cp "$ICONTMP/icon-1024.png" "$PNG"
fi
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Iterum</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>$BUNDLE_ID.library-item</string>
      <key>UTTypeDescription</key><string>Iterum library item</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
  <key>NSAppleEventsUsageDescription</key><string>Iterum types your prompt into the Terminal or iTerm2 tab where the agent you picked is running.</string>
</dict>
</plist>
PLIST

# Inside out: the helper first, then the bundle (no --deep, which can sign things wrongly).
SIGN=(codesign --force --sign "$IDENTITY")
if [[ "$HARDENED" == 1 ]]; then SIGN+=(--options runtime); fi
if [[ "$IDENTITY" != "-" ]]; then SIGN+=(--timestamp); fi
echo "▸ Signing ($([[ "$IDENTITY" == "-" ]] && echo ad-hoc || echo "$IDENTITY")$([[ "$HARDENED" == 1 ]] && echo ", hardened runtime"))"
"${SIGN[@]}" --identifier "$BUNDLE_ID.cli" "$APP/Contents/Helpers/iterum"
if [[ "$HARDENED" == 1 ]]; then
  "${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"
else
  "${SIGN[@]}" "$APP"
fi
codesign --verify --strict --verbose=1 "$APP" 2>&1 | sed 's/^/  /'

if [[ "$INSTALL" == 1 ]]; then
  echo "▸ Installing to /Applications"
  rm -rf "/Applications/$(basename "$APP")"
  cp -R "$APP" /Applications/
  mkdir -p "$HOME/.local/bin"
  ln -sf "/Applications/$(basename "$APP")/Contents/Helpers/iterum" "$HOME/.local/bin/iterum"
  echo "  CLI linked → ~/.local/bin/iterum"
fi

echo "✓ $APP"
