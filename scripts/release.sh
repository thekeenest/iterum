#!/usr/bin/env bash
# Builds a universal, Developer ID–signed, notarized and stapled Iterum-<version>.dmg in ./dist,
# and with --publish attaches it to a GitHub release.
#
#   scripts/release.sh --identity "Developer ID Application: Your Name (TEAMID)" --profile iterum
#   scripts/release.sh … --publish            also push main, tag v<version>, create the release
#   scripts/release.sh --dry-run              everything except signing and notarizing (ad-hoc,
#                                             hardened): checks the build, bundle and .dmg locally
#
# One-time setup (needs an Apple Developer Program membership):
#   1. Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates ▸ + ▸ Developer ID Application
#      (or create it at developer.apple.com and double-click the .cer). Check it with:
#        security find-identity -v -p codesigning
#   2. Create an app-specific password at account.apple.com ▸ Sign-In and Security, then store it
#      in the keychain under a profile name (the password never touches this repo):
#        xcrun notarytool store-credentials iterum --apple-id you@example.com --team-id TEAMID
#   3. gh auth status   (for --publish)
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY=""; PROFILE=""; PUBLISH=0; DRY=0; NOTES=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --identity) IDENTITY="${2:?}"; shift 2 ;;
    --profile) PROFILE="${2:?}"; shift 2 ;;
    --notes) NOTES="${2:?}"; shift 2 ;;
    --publish) PUBLISH=1; shift ;;
    --dry-run) DRY=1; shift ;;
    *) echo "unknown option $1"; exit 1 ;;
  esac
done

VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' scripts/build-app.sh)"
[[ -n "$VERSION" ]] || { echo "✗ couldn't read VERSION from scripts/build-app.sh"; exit 1; }
CLI_VERSION="$(sed -n 's/.*let version = "\(.*\)".*/\1/p' Sources/iterum/main.swift | head -1)"
[[ "$CLI_VERSION" == "$VERSION" ]] || { echo "✗ version mismatch: app $VERSION, CLI $CLI_VERSION"; exit 1; }
TAG="v$VERSION"; APP="dist/Iterum.app"; DMG="dist/Iterum-$VERSION.dmg"
fail() { echo "✗ $*"; exit 1; }
step() { echo; echo "▸ $*"; }

# ── Preflight: fail before a ten-minute build, not after it ──────────────────────────────────────
step "Preflight ($VERSION)"
if [[ "$DRY" == 0 ]]; then
  [[ -n "$IDENTITY" && -n "$PROFILE" ]] || fail "pass --identity and --profile (or --dry-run); see the header of this script"
  ids="$(security find-identity -v -p codesigning)"
  [[ "$ids" == *"\"$IDENTITY\""* ]] \
    || fail "no valid signing identity named \"$IDENTITY\" in the keychain (security find-identity -v -p codesigning)"
  [[ "$IDENTITY" == "Developer ID Application:"* ]] || fail "notarization needs a \"Developer ID Application\" certificate"
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
    || fail "notary profile \"$PROFILE\" doesn't work (xcrun notarytool store-credentials $PROFILE …)"
fi
if [[ "$PUBLISH" == 1 ]]; then
  [[ "$DRY" == 0 ]] || fail "--publish can't be combined with --dry-run"
  [[ -z "$(git status --porcelain)" ]] || fail "commit or stash your changes first; the release must match a commit"
  gh auth status >/dev/null 2>&1 || fail "gh isn't signed in (gh auth login)"
  git fetch -q origin main
  git merge-base --is-ancestor origin/main HEAD || fail "HEAD doesn't contain origin/main; a release never force-pushes"
  ! gh release view "$TAG" >/dev/null 2>&1 || fail "release $TAG already exists"
fi
echo "  ok"

# ── Build and sign ───────────────────────────────────────────────────────────────────────────────
step "Building a universal app"
if [[ "$DRY" == 1 ]]; then scripts/build-app.sh --universal --hardened; else scripts/build-app.sh --universal --sign "$IDENTITY"; fi

step "Checking the bundle"
for f in "$APP/Contents/MacOS/Iterum" "$APP/Contents/Helpers/iterum"; do
  archs="$(lipo -archs "$f")"
  [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || fail "$f is not universal ($archs)"
  sig="$(codesign -dv "$f" 2>&1)"   # captured: grep -q in a pipe would trip pipefail
  [[ "$sig" == *"flags="*"runtime"* ]] || fail "$f is not signed with the hardened runtime"
done
ents="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
[[ "$ents" == *"automation.apple-events"* ]] || fail "the Apple Events entitlement is missing"
codesign --verify --deep --strict "$APP" || fail "the signature doesn't verify"
[[ "$("$APP/Contents/Helpers/iterum" --version)" == "$VERSION" ]] \
  || fail "the bundled CLI doesn't report $VERSION"
echo "  universal (arm64 + x86_64), hardened runtime, entitlements, CLI $VERSION"

notarize() {  # notarize <file>: submit, wait, and print Apple's log if it's rejected
  local out id status
  out="$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json)" || true
  id="$(echo "$out" | sed -n 's/.*"id" *: *"\([^"]*\)".*/\1/p' | head -1)"
  status="$(echo "$out" | sed -n 's/.*"status" *: *"\([^"]*\)".*/\1/p' | head -1)"
  echo "  $(basename "$1"): ${status:-no answer} ${id:+(submission $id)}"
  if [[ "$status" != "Accepted" ]]; then
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" || echo "$out"
    fail "notarization of $(basename "$1") was not accepted"
  fi
}

# ── Notarize the app, so it opens offline even after it's copied out of the disk image ──────────
if [[ "$DRY" == 0 ]]; then
  step "Notarizing the app (usually 1–5 minutes)"
  ZIP="dist/Iterum-$VERSION-notarize.zip"; rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"; rm -f "$ZIP"
  xcrun stapler staple -q "$APP" && xcrun stapler validate -q "$APP" || fail "stapling the app failed"
  spctl --assess --type execute "$APP" || fail "Gatekeeper rejects the app"
  echo "  stapled; Gatekeeper accepts it"
fi

# ── Disk image: the app and an Applications shortcut to drag it onto ─────────────────────────────
step "Making $DMG"
STAGE="$(mktemp -d)"; trap 'rm -rf "${STAGE:?}"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "Iterum $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG"
hdiutil verify -quiet "$DMG" || fail "the disk image doesn't verify"

if [[ "$DRY" == 0 ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
  step "Notarizing the disk image"
  notarize "$DMG"
  xcrun stapler staple -q "$DMG" && xcrun stapler validate -q "$DMG" || fail "stapling the disk image failed"
  spctl --assess --type open --context context:primary-signature "$DMG" || fail "Gatekeeper rejects the disk image"
  echo "  stapled; Gatekeeper accepts it"
fi

# ── Check what a downloader gets: mount it and look inside ───────────────────────────────────────
step "Checking the disk image"
MNT="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MNT" "$DMG"
inside="$(ls "$MNT")"
codesign --verify --deep --strict "$MNT/Iterum.app" || { hdiutil detach -quiet "$MNT"; fail "the app inside the image doesn't verify"; }
[[ "$DRY" == 1 ]] || xcrun stapler validate -q "$MNT/Iterum.app" || { hdiutil detach -quiet "$MNT"; fail "the app inside the image isn't stapled"; }
hdiutil detach -quiet "$MNT"; rmdir "$MNT"
[[ "$inside" == *"Iterum.app"* && "$inside" == *"Applications"* ]] || fail "the image should hold Iterum.app and Applications"
SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "  $(du -h "$DMG" | cut -f1)  sha256 $SHA"

if [[ "$DRY" == 1 ]]; then echo; echo "✓ dry run passed: $DMG (ad-hoc signed, not for distribution)"; exit 0; fi
if [[ "$PUBLISH" == 0 ]]; then echo; echo "✓ $DMG is signed, notarized and stapled. Publish with --publish."; exit 0; fi

# ── Publish ──────────────────────────────────────────────────────────────────────────────────────
step "Publishing $TAG"
git push origin HEAD:main
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git tag -a "$TAG" -m "Iterum $VERSION"
git push origin "$TAG"
BODY="$(mktemp)"
{ [[ -n "$NOTES" ]] && cat "$NOTES" && echo
  echo "### Install"
  echo "Download **Iterum-$VERSION.dmg**, open it and drag Iterum to Applications. Requires macOS 26 on Apple silicon or Intel."
  echo "The \`iterum\` command line tool is inside the app: Settings ▸ Agents ▸ Install to ~/.local/bin."
  echo
  echo "SHA-256 \`$SHA\`"; } > "$BODY"
cp "$DMG" dist/Iterum.dmg   # a stable name, for releases/latest/download/Iterum.dmg
gh release create "$TAG" "$DMG" dist/Iterum.dmg --verify-tag --title "Iterum $VERSION" --notes-file "$BODY"
rm -f "$BODY"
echo; echo "✓ released: $(gh release view "$TAG" --json url -q .url)"
