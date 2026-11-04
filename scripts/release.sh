#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds Shortcake, signs it with your Developer ID certificate, has Apple notarize
# it, and packages it as build/release/Shortcake-<version>.dmg.
# One-time setup: see "Releasing" in README.md.
#
# Options (environment variables):
#   TEAM_ID         Apple team ID (default: DEVELOPMENT_TEAM from Config/Local.xcconfig)
#   NOTARY_PROFILE  name given to `xcrun notarytool store-credentials` (default: shortcake-notary)
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(sed -n 's/^MARKETING_VERSION = //p' Config/Shortcake.xcconfig)
team=${TEAM_ID:-$(sed -n 's/^DEVELOPMENT_TEAM = //p' Config/Local.xcconfig 2>/dev/null || true)}
profile=${NOTARY_PROFILE:-shortcake-notary}
out=build/release
[ -n "$team" ] || { echo "Set TEAM_ID or DEVELOPMENT_TEAM in Config/Local.xcconfig"; exit 1; }

identity=$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application: .*($team)\)\"/\1/p" | head -1)
[ -n "$identity" ] || { echo "No Developer ID Application certificate for team $team. See README › Releasing."; exit 1; }

echo "==> Building Shortcake $version"
rm -rf "$out"
mkdir -p "$out"
log="$out/build.log"
if ! xcodebuild -project Shortcake.xcodeproj -scheme Shortcake -configuration Release \
    -derivedDataPath "$out/derived" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" \
    OTHER_CODE_SIGN_FLAGS="--timestamp" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    build > "$log" 2>&1; then
    grep -E "error:" "$log" || tail -n 30 "$log"
    echo "The build failed. Full log: $log"
    exit 1
fi
grep -E "warning:|BUILD" "$log" || true
app="$out/derived/Build/Products/Release/Shortcake.app"
codesign --verify --strict --verbose=2 "$app"
# Apple rejects apps that still allow a debugger to attach (Xcode adds this by default).
if codesign -d --entitlements - "$app" 2>/dev/null | grep -q "get-task-allow"; then
    echo "The app still has the get-task-allow (debugging) entitlement; notarization would fail."
    exit 1
fi

echo "==> Packaging"
stage="$out/stage"
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
dmg="$out/Shortcake-$version.dmg"
hdiutil create -volname "Shortcake $version" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
codesign --sign "$identity" --timestamp "$dmg"

echo "==> Notarizing (usually a few minutes)"
result=$(xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait --output-format json)
status=$(plutil -extract status raw -o - - <<< "$result")
if [ "$status" != "Accepted" ]; then
    echo "Notarization result: $status. Apple's report:"
    xcrun notarytool log "$(plutil -extract id raw -o - - <<< "$result")" --keychain-profile "$profile"
    exit 1
fi
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"

echo "==> Done: $dmg"
