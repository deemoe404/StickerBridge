#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$PWD/work/mac/native"
mkdir -p "$build"
args=()
name="StickerWriter"
if [[ "${1:-}" == "--trial" ]]; then args=(-D BRIDGE_TESTING); name=TrialWriter; fi
flags=(-target arm64-apple-macosx27.0 -swift-version 5 -module-cache-path "$PWD/work/mac/cache")
xcrun swiftc "${flags[@]}" -emit-module -module-name Stickers -enable-library-evolution Sources/Shim/Stickers.swift -emit-module-path "$build/Stickers.swiftmodule"
xcrun swiftc "${flags[@]}" -whole-module-optimization -I "$build" ${args[@]+"${args[@]}"} -c Sources/Models/*.swift Sources/Writer/*.swift -o "$build/$name.o"
xcrun nm -u "$build/$name.o" | awk '/Stickers|STKSticker/{print $NF}' > "$build/symbols"
test -s "$build/symbols"
xcrun clang Sources/Shim/CheckExports.c -o "$build/CheckExports"
"$build/CheckExports" < "$build/symbols"
{
  echo "--- !tapi-tbd"
  echo "tbd-version: 4"
  echo "targets: [ arm64-macos ]"
  echo "install-name: '/System/Library/PrivateFrameworks/Stickers.framework/Versions/A/Stickers'"
  echo "exports:"
  echo "  - targets: [ arm64-macos ]"
  echo "    symbols:"
  sed "s/^/      - '/;s/$/'/" "$build/symbols"
  echo "..."
} > "$build/libStickers.tbd"
xcrun swiftc "${flags[@]}" "$build/$name.o" -L "$build" -lStickers -o "$build/$name"
codesign --force --sign - --timestamp=none "$build/$name"
