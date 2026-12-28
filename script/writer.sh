#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - Resources/Info.plist)
build="$PWD/work/mac/native"
mkdir -p "$build"
args=()
name="StickerWriter"
if [[ "${1:-}" == "--trial" ]]; then args=(-D BRIDGE_TESTING); name=TrialWriter; fi
flags=(-target arm64-apple-macosx"$minimum" -swift-version 5 -module-cache-path "$PWD/work/mac/cache")
xcrun swiftc "${flags[@]}" -emit-module -module-name Stickers -enable-library-evolution Sources/Shim/Stickers.swift -emit-module-path "$build/Stickers.swiftmodule"
mkdir -p "$build/strings"
xcrun swiftc "${flags[@]}" -emit-localized-strings -emit-localized-strings-path "$build/strings" -whole-module-optimization -I "$build" ${args[@]+"${args[@]}"} -c Sources/Models/*.swift Sources/Writer/*.swift -o "$build/$name.o"
xcrun nm -u "$build/$name.o" | awk '/Stickers|STKSticker/{print $NF}' > "$build/symbols"
test -s "$build/symbols"
xcrun clang -target arm64-apple-macosx"$minimum" Sources/Shim/CheckExports.c -o "$build/CheckExports"
"$build/CheckExports" < "$build/symbols"
# Use the SDK's own export list. A missing entry must fail at link time.
frameworks="$(xcrun --sdk macosx --show-sdk-path)/System/Library/PrivateFrameworks"
xcrun swiftc "${flags[@]}" "$build/$name.o" -F "$frameworks" -framework Stickers -o "$build/$name"
codesign --force --sign - --timestamp=none "$build/$name"
