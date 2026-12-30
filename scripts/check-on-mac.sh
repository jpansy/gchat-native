#!/bin/bash
# Builds the check version of the app and lets it check on this Mac what the unit tests
# cannot: notifications, the Dock icon, a restart and a start at login.
#
# Usage: scripts/check-on-mac.sh
#
# The check version is an app of its own, "gchat-native Check", with its own data. It
# opens windows for a moment. The first time, allow its notifications.
#
# It is signed with a "Developer ID Application" certificate if there is one, so that
# macOS remembers the permission. If there are several, set SIGNING_IDENTITY.

set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }
step() { echo "==> $*"; }

name="gchat-native Check"
work="build/check"
mkdir -p "$work"
rm -rf "${work:?}/reports" "${work:?}/${name:?}.app"
mkdir "$work/reports"

step "Building"
xcodebuild -project gchat-native.xcodeproj -scheme "$name" -configuration Debug \
    -derivedDataPath "$work/derived" -destination "platform=macOS" \
    build > "$work/build.log" 2>&1 \
    || { grep -E "error:" "$work/build.log" >&2; fail "build failed, see $work/build.log"; }
swiftc -swift-version 6 -o "$work/run" CheckApp/CheckPlan.swift scripts/check-on-mac/main.swift
ditto "$work/derived/Build/Products/Debug/$name.app" "$work/$name.app"

names="$(security find-identity -v -p codesigning \
    | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)"
identity="${SIGNING_IDENTITY:-$names}"
[[ "$identity" != *$'\n'* ]] || fail "several certificates found; set SIGNING_IDENTITY"
if [[ -z "$identity" ]]; then
    identity="-"
    echo "No certificate found, so macOS can ask for the permission again after each build."
fi
step "Signing"
codesign --force --deep --sign "$identity" "$work/$name.app" 2> "$work/sign.log" \
    || { cat "$work/sign.log" >&2; fail "signing failed"; }

step "Checking"
"$work/run" "$PWD/$work/$name.app" "$PWD/$work/reports"
