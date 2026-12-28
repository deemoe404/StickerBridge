#!/bin/bash
# Render the shipping icon without using any installed app or user's photos.
set -euo pipefail
cd "$(dirname "$0")/.."
mac_developer="${DEVELOPER_DIR:-$(xcode-select -p)}"
tool="$(dirname "$mac_developer")/Applications/Icon Composer.app/Contents/Executables/ictool"
test -x "$tool" || { echo "请为命令行工具选择包含 Icon Composer 的 Xcode。"; exit 1; }
dst="$PWD/work/mac/icon-previews"
mkdir -p "$dst" "$PWD/work/mac/AppIcon.iconset"
render() {
    local mode="$1" edge="$2" file="$3"
    "$tool" "$PWD/Resources/AppIcon.icon" --export-image --output-file "$file" \
      --platform macOS --rendition "$mode" --width "$edge" --height "$edge" --scale 1 >/dev/null
    test -s "$file"
    sips -g pixelWidth -g pixelHeight "$file" | awk -v size="$edge" '/pixel(Height|Width)/ && $2 == size {n++} END {exit (n == 2 ? 0 : 1)}'
}
for mode in Light Dark ClearLight ClearDark TintedLight TintedDark; do
    render "$mode" 256 "$dst/$mode.png"
done
for edge in 16 32 128; do render Light "$edge" "$dst/Light-$edge.png"; done
# The offline sticker tests also use these two known-size, non-personal PNGs.
cp "$dst/Light.png" "$PWD/work/mac/AppIcon.iconset/icon_256x256.png"
cp "$dst/Light-128.png" "$PWD/work/mac/AppIcon.iconset/icon_128x128.png"
echo "已验证 6 种系统图标外观和 16、32、128 点预览"
