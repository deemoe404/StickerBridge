#!/bin/bash
# Create and verify release assets locally. Never publish or export the signing key.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
release="$PWD/outputs/Stickie $version"
archive="Stickie-$version-arm64.zip"
account=local.stickerbridge.mac
base="https://github.com/deemoe404/StickerBridge/releases"
tools="$PWD/work/sparkle/bin"
test -f "$release/$archive"
./script/sparkle.sh
stage=$(mktemp -d "$PWD/work/update-XXXXXXXX")
mkdir "$stage/assets"
cp "$release/$archive" "$stage/assets/"
ditto -x -k "$stage/assets/$archive" "$stage/unpacked"
app="$stage/unpacked/Stickie.app"
codesign --verify --strict --deep "$app"
diff -qr --no-dereference "$app" "$release/Stickie.app"
info="$app/Contents/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion SUPublicEDKey SUFeedURL; do
    test "$(plutil -extract "$key" raw -o - "$info")" = "$(plutil -extract "$key" raw -o - Resources/Info.plist)"
done
test "$(plutil -extract CFBundleIdentifier raw -o - "$info")" = "$account"
test "$(plutil -extract SUFeedURL raw -o - "$info")" = "$base/latest/download/appcast.xml"
test "$(plutil -extract SUPublicEDKey raw -o - "$info")" = "$("$tools/generate_keys" --account "$account" -p)"
for key in SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
    test "$(plutil -extract "$key" raw -o - "$info")" = true
done
prefix="$base/download/v$version/"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$prefix" "$stage/assets"
cd "$stage/assets"
"$tools/sign_update" --account "$account" --verify appcast.xml
signature=$(/usr/bin/python3 - "$info" "$archive" "$prefix" <<'PY'
import os, plistlib, sys, xml.etree.ElementTree as ET
info, archive, prefix = sys.argv[1:]
with open(info, "rb") as f:
    metadata = plistlib.load(f)
root = ET.parse("appcast.xml")
[item] = root.findall("./channel/item")
assert root.findtext("./channel/{*}bundleIdentifier") == metadata["CFBundleIdentifier"]
assert item.findtext("{*}hardwareRequirements") == "arm64"
assert item.findtext("{*}version") == metadata["CFBundleVersion"]
assert item.findtext("{*}shortVersionString") == metadata["CFBundleShortVersionString"]
assert item.findtext("{*}minimumSystemVersion") == metadata["LSMinimumSystemVersion"]
enclosure = item.find("enclosure")
assert enclosure.get("url") == prefix + archive
assert int(enclosure.get("length")) == os.path.getsize(archive)
print(next(v for k,v in enclosure.attrib.items() if k.endswith("}edSignature")))
PY
)
"$tools/sign_update" --account "$account" --verify "$archive" "$signature"
shasum -a 256 "$archive" appcast.xml > SHA256SUMS.txt
cmp "$archive" "$release/$archive"
cp appcast.xml SHA256SUMS.txt "$release/"
cd "$release"
shasum -a 256 -c SHA256SUMS.txt
echo "Local assets verified: $release"
