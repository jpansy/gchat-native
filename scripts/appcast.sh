#!/bin/bash
# Adds the DMG of the current version to the update list, build/pages/appcast.xml.
# Run it after scripts/release.sh. It does not upload anything.
#
# Needs the private update key in the keychain, see README.md.

set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }

app="build/release-work/dmg/gchat-native.app"
tools="build/release-work/derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
[[ -d "$app" && -x "$tools/generate_appcast" ]] || fail "run scripts/release.sh first"

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
feed="$(plutil -extract SUFeedURL raw "$app/Contents/Info.plist")"
dmg="build/dist/gchat-native-$version.dmg"
[[ -f "$dmg" ]] || fail "$dmg is missing"
xcrun stapler validate -q "$dmg" || fail "$dmg is not notarized"

rm -rf build/pages
mkdir -p build/pages build/pages-work
rm -rf build/pages-work/*
cp "$dmg" build/pages-work/

# Keep the entries of earlier versions. Only a missing list means a first release.
status="$(curl -sL -o build/pages-work/appcast.xml -w '%{http_code}' "$feed")" \
    || fail "cannot reach $feed"
case "$status" in
    200) ;;
    404) echo "No update list at $feed yet; creating the first one."
         rm -f build/pages-work/appcast.xml ;;
    *) fail "$feed answered with status $status" ;;
esac

"$tools/generate_appcast" --account gchat-native --maximum-deltas 0 \
    --download-url-prefix "https://github.com/jpansy/gchat-native/releases/download/v$version/" \
    build/pages-work
cp build/pages-work/appcast.xml build/pages/
grep -q "sparkle:edSignature" build/pages/appcast.xml || fail "the update list is not signed"

echo "build/pages/appcast.xml"
