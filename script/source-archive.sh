#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
release="outputs/Stickie $version"
mkdir -p "$release" work
out=$(mktemp -d "$PWD/work/source-XXXXXXXX")
mkdir "$out/Stickie"
cp -R Sources Tests Resources script docs README.md LICENSE CHANGELOG.md .gitignore "$out/Stickie/"
ditto --norsrc --noextattr -c -k --keepParent "$out/Stickie" "$out/Stickie-Source.zip"
mv "$out/Stickie-Source.zip" "$release/"
