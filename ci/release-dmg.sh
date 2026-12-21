#!/bin/bash
# Builds the release disk image (decision D6): a universal Release build, signed with Developer ID
# and the hardened runtime, in a signed DMG that Apple has notarised.
#
#   ci/release-dmg.sh            build, sign and pack; notarise too when ZDD_NOTARY_PROFILE is set
#   ci/release-dmg.sh --notarize notarise and staple the signed disk image made before
#   ci/release-dmg.sh --test     rehearsal with an ad-hoc signature, no notarisation; the file is
#                                named "…-TEST-unsigned.dmg" and Gatekeeper refuses it elsewhere
#   SKIP_BUILD=1 …               packs the app already built from this same commit
#
# Nothing about the signer is kept in the repository (AGENTS.md). From the environment:
#   ZDD_SIGN_IDENTITY   name or SHA-1 of a "Developer ID Application" certificate in the keychain;
#                       needed only when there is more than one
#   ZDD_NOTARY_PROFILE  the profile made with `xcrun notarytool store-credentials <name>`
set -euo pipefail
cd "$(dirname "$0")/.."

mode=release
case "${1:-}" in
  "") ;;
  --test) mode=test ;;
  --notarize) mode=notarize ;;
  *) echo "usage: ci/release-dmg.sh [--test | --notarize]" >&2; exit 2 ;;
esac
fail() { echo "error: $*" >&2; exit 1; }
say() { printf '\n== %s\n' "$*"; }

# What is packed must be what is tagged.
version=$(sed 's/^v//' VERSION.txt)
grep -q "CFBundleShortVersionString: \"$version\"" project.yml || fail "VERSION.txt ($version) and project.yml differ"
commit=$(git rev-parse HEAD)
dmg="build/release/ZoxDiffDesk-$version.dmg"

checksum() { (cd "$(dirname "$dmg")" && shasum -a 256 "$(basename "$dmg")" | tee "$(basename "$dmg").sha256"); ls -lh "$dmg"; }

notarize() {
  say "Notarising (uploads the disk image to Apple)"
  xcrun notarytool submit "$dmg" --keychain-profile "$ZDD_NOTARY_PROFILE" --wait | tee build/release/notary.log
  # `submit --wait` exits 0 for a refused upload too.
  grep -q 'status: Accepted' build/release/notary.log || fail "not accepted; run: xcrun notarytool log <id> --keychain-profile $ZDD_NOTARY_PROFILE"
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
  say "Release ready"
  checksum
}

if [ "$mode" = notarize ]; then
  [ -n "${ZDD_NOTARY_PROFILE:-}" ] || fail "set ZDD_NOTARY_PROFILE (xcrun notarytool store-credentials <name>)"
  codesign --verify --strict "$dmg" || fail "$dmg is missing or not signed; run ci/release-dmg.sh first"
  notarize
  exit 0
fi

if [ "$mode" = release ]; then
  # This script may be newer than the tag; everything that goes into the app may not.
  [ -z "$(git status --porcelain -- App Packages Package.swift project.yml VERSION.txt)" ] || fail "the app's sources have uncommitted changes"
  git diff --quiet "v$version" -- App Packages Package.swift project.yml VERSION.txt || fail "the app's sources differ from tag v$version"
fi

if [ "$mode" = release ]; then
  found=$(security find-identity -v -p codesigning | grep 'Developer ID Application' || true)
  if [ -n "${ZDD_SIGN_IDENTITY:-}" ]; then
    found=$(grep -F "$ZDD_SIGN_IDENTITY" <<<"$found" || true)
  fi
  [ -n "$found" ] || fail "no matching \"Developer ID Application\" certificate with its private key in the keychain"
  [ "$(wc -l <<<"$found")" -eq 1 ] || fail "several certificates match; set ZDD_SIGN_IDENTITY to one SHA-1:
$found"
  identity=$(awk '{print $2}' <<<"$found")
  stamp=(--timestamp)
else
  identity=-
  stamp=(--timestamp=none)
  dmg="build/release/ZoxDiffDesk-$version-TEST-unsigned.dmg"
fi

derived=build/release/DerivedData
app="$derived/Build/Products/Release/ZoxDiffDesk.app"
mkdir -p build/release
if [ "${SKIP_BUILD:-}" = 1 ]; then
  [ "$(cat build/release/built-commit 2>/dev/null)" = "$commit" ] || fail "the app in build/release was not built from $commit"
else
  say "Building $version ($(git rev-parse --short HEAD)) for arm64 and x86_64"
  rm -f build/release/built-commit
  xcodegen generate --quiet
  xcodebuild -project ZoxDiffDesk.xcodeproj -scheme ZoxDiffDesk -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build > build/release/build.log 2>&1 \
    || { tail -n 30 build/release/build.log; fail "the build failed; see build/release/build.log"; }
  echo "$commit" > build/release/built-commit
fi

say "Packing a copy of the app"
stage=$(mktemp -d "${TMPDIR:-/tmp}/zdd-dmg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
# mktemp makes it private, and the disk image's top folder takes these permissions.
chmod 755 "$stage"
ditto "$app" "$stage/ZoxDiffDesk.app"
ln -s /Applications "$stage/Applications"
app="$stage/ZoxDiffDesk.app"
python3 ci/check-privacy.py --app "$app"
[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version" ] || fail "the app has another version"
archs=$(lipo -archs "$app/Contents/MacOS/ZoxDiffDesk")
for a in arm64 x86_64; do [[ " $archs " == *" $a "* ]] || fail "the app lacks $a ($archs)"; done
echo "architectures: $archs"

say "Signing the app"
# The app holds resource bundles only, no nested code; if that changes, sign the inside first.
nested=$(find "$app/Contents" -type f ! -path '*/MacOS/ZoxDiffDesk' -exec sh -c 'file -b "$1" | grep -q Mach-O && echo "$1"' _ {} \;)
[ -z "$nested" ] || fail "nested code to sign first: $nested"
codesign --force --options runtime "${stamp[@]}" --entitlements App/Resources/ZoxDiffDesk.entitlements --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"
details=$(codesign -d --verbose=4 "$app" 2>&1)
grep -E '^(Identifier|Authority|TeamIdentifier|Timestamp|CodeDirectory)' <<<"$details"
grep -q 'flags=.*runtime' <<<"$details" || fail "the hardened runtime is off"
if codesign -d --entitlements - "$app" 2>/dev/null | grep -q get-task-allow; then fail "get-task-allow is set; notarisation would refuse the app"; fi

say "Making the disk image"
rm -f "$dmg"
hdiutil create -quiet -volname "ZoxDiffDesk $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
hdiutil verify -quiet "$dmg"

if [ "$mode" = test ]; then
  say "Rehearsal done; NOT a release"
  checksum
  exit 0
fi
codesign --force "${stamp[@]}" --sign "$identity" "$dmg"
codesign --verify --strict --verbose=2 "$dmg"
if [ -n "${ZDD_NOTARY_PROFILE:-}" ]; then
  notarize
else
  say "Signed, NOT notarised yet: Gatekeeper still refuses a downloaded copy"
  echo "next: ZDD_NOTARY_PROFILE=<name> ci/release-dmg.sh --notarize"
  checksum
fi
