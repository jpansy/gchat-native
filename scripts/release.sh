#!/bin/bash
# Builds a universal DMG in build/dist.
#
# Usage: scripts/release.sh [--unsigned]
#
#   --unsigned   Sign ad hoc and skip notarization, to test the script without
#                an Apple developer account. Do not distribute the result.
#
# A normal run needs:
#   - a "Developer ID Application" certificate in the keychain. If there are
#     several, set SIGNING_IDENTITY to the full name of the one to use.
#   - a notarytool profile in the keychain, named gchat-native or as set in
#     NOTARY_PROFILE. Create it once with:
#       xcrun notarytool store-credentials gchat-native

set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }
step() { echo "==> $*"; }

unsigned=false
case "${1:-}" in
    "") ;;
    --unsigned) unsigned=true ;;
    *) fail "unknown option: $1" ;;
esac

app_name="gchat-native"
profile="${NOTARY_PROFILE:-gchat-native}"
work="build/release-work"
dist="build/dist"

if $unsigned; then
    identity="-"
    # The hardened runtime only loads frameworks signed by the same team, which
    # ad hoc signatures do not have.
    sign_options=()
else
    [[ -z "$(git status --porcelain)" ]] || fail "commit your changes first"
    [[ -n "$(plutil -extract SUPublicEDKey raw Config/Info.plist)" ]] \
        || fail "SUPublicEDKey is empty in Config/Info.plist; see README.md"
    names="$(security find-identity -v -p codesigning \
        | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)"
    identity="${SIGNING_IDENTITY:-$names}"
    [[ -n "$identity" ]] || fail "no valid Developer ID Application certificate found"
    [[ "$identity" != *$'\n'* ]] || fail "several certificates found; set SIGNING_IDENTITY"
    grep -qxF "$identity" <<< "$names" || fail "certificate not found: $identity"
    sign_options=(--timestamp --options runtime)
    # Find out now, not after the build.
    xcrun notarytool history --keychain-profile "$profile" > /dev/null \
        || fail "notarytool profile \"$profile\" does not work"
fi

rm -rf "$work"
mkdir -p "$work/dmg" "$dist"

step "Building"
xcodebuild -project gchat-native.xcodeproj -scheme gchat-native \
    -configuration Release -derivedDataPath "$work/derived" \
    -destination "generic/platform=macOS" \
    build > "$work/build.log" 2>&1 \
    || { grep -E "error:" "$work/build.log" >&2; fail "build failed, see $work/build.log"; }

app="$work/dmg/$app_name.app"
ditto "$work/derived/Build/Products/Release/$app_name.app" "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
dmg="$dist/$app_name-$version.dmg"
if $unsigned; then dmg="$dist/$app_name-$version-unsigned.dmg"; fi

if ! $unsigned && git rev-parse -q --verify "refs/tags/v$version" > /dev/null; then
    fail "version $version is already tagged; raise the version first"
fi

for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/$app_name" -verify_arch "$arch" || fail "$arch is missing"
done

step "Looking for test code"
# Names that only the simulated page and the check version contain.
for marker in SimulatedSession SimulatedChat CheckVersion CheckRun; do
    grep -rqwF "$marker" SimulatedChat CheckApp || fail "the marker $marker is out of date"
    if grep -rqaF "$marker" "$app"; then fail "the app contains test code: $marker"; fi
done

step "Signing the app"
sign() {
    codesign --force ${sign_options[@]+"${sign_options[@]}"} --sign "$identity" "$@"
}
# Nested code first, because each signature covers what is inside.
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
sign --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
sign "$sparkle/XPCServices/Installer.xpc"
sign "$sparkle/Autoupdate"
sign "$sparkle/Updater.app"
sign "$app/Contents/Frameworks/Sparkle.framework"
sign "$app"
codesign --verify --deep --strict "$app"

step "Creating the DMG"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname "$app_name" -srcfolder "$work/dmg" -fs HFS+ -format UDZO "$dmg"
sign "$dmg"

if ! $unsigned; then
    step "Notarizing (this can take a few minutes)"
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait | tee "$work/notary.log"
    grep -q "status: Accepted" "$work/notary.log" \
        || fail "not accepted; run: xcrun notarytool log <id> --keychain-profile $profile"
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi

step "Done"
echo "$dmg"
shasum -a 256 "$dmg"
