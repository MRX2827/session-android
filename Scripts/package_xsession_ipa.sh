#!/bin/bash
# Turns an unsigned archive into an .ipa which can be signed with any Apple ID (Sideloader, AltStore, SideStore, etc.).
#
# The app and its extensions get an ad-hoc signature purely to embed their App Group entitlement: signing tools read it to know
# which App Group they have to register, and without a shared App Group the app cannot open its database.
#
# Usage: package_xsession_ipa.sh <path to .xcarchive> <output .ipa>
set -euo pipefail

ARCHIVE="$1"
OUTPUT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/Payload"
cp -R "$ARCHIVE/Products/Applications/Session.app" "$WORK/Payload/Xsession.app"
APP="$WORK/Payload/Xsession.app"

GROUP="$(/usr/libexec/PlistBuddy -c 'Print :AppGroupsId' "$APP/Info.plist")"
[ -n "$GROUP" ] || { echo "error: AppGroupsId is missing from Info.plist"; exit 1; }

cat > "$WORK/entitlements.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.application-groups</key>
	<array><string>$GROUP</string></array>
</dict>
</plist>
PLIST

find "$APP" -name _CodeSignature -type d -prune -exec rm -rf {} +
find "$APP" \( -name '*.framework' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' item; do
    codesign --force --sign - "$item"
done
find "$APP/PlugIns" -maxdepth 1 -name '*.appex' -print0 | while IFS= read -r -d '' item; do
    codesign --force --sign - --entitlements "$WORK/entitlements.plist" "$item"
done
codesign --force --sign - --entitlements "$WORK/entitlements.plist" "$APP"
codesign --verify --deep "$APP"

rm -f "$OUTPUT"
(cd "$WORK" && zip -qry "$OUTPUT" Payload)
shasum -a 256 "$OUTPUT"
