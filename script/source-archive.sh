#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
release="outputs/贴纸桥 $version"
mkdir -p "$release" work
out=$(mktemp -d "$PWD/work/source-XXXXXXXX")
mkdir "$out/StickerBridge"
cp -R Sources Tests Resources script docs README.md CHANGELOG.md .gitignore "$out/StickerBridge/"
ditto --norsrc --noextattr -c -k --keepParent "$out/StickerBridge" "$out/贴纸桥-源码.zip"
mv "$out/贴纸桥-源码.zip" "$release/"
