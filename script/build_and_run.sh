#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - Resources/Info.plist)
mode="${1:-run}"
case "$mode" in
    run|--build-only|--debug|--logs|--telemetry|--verify|--gallery|--build-gallery) ;;
    *) echo "用法 ./script/build_and_run.sh [--build-only|--verify|--debug|--logs|--telemetry|--gallery|--build-gallery]"; exit 2;;
esac
mkdir -p work/mac/cache outputs
product="StickerBridge"
bundle="local.stickerbridge.mac"
helper=StickerWriter
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
release="$PWD/outputs/贴纸桥 $version"
app="$release/贴纸桥.app"
extra=()
trial=()
if [[ "$mode" == --gallery || "$mode" == --build-gallery ]]; then
    product=StickerBridgeQA
    bundle="local.stickerbridge.mac.qa"
    helper=TrialWriter
    app="$PWD/work/贴纸桥验收.app"
    extra=(-D BRIDGE_TESTING Tests/Gallery*.swift)
    trial=(--trial)
fi
# Only consider the exact build. Don't interrupt another installed version
# or terminate a window with pending imports or file promises.
our_pid() {
    local pid path
    while read -r pid; do
        [[ -n "$pid" ]] || continue
        path=$(ps -p "$pid" -o comm= || true)
        if [[ "$path" == "$app/Contents/MacOS/$product" ]]; then printf '%s\n' "$pid"; return 0; fi
    done < <(pgrep -x "$product" || true)
    return 1
}
if our_pid >/dev/null; then echo "这个版本正在运行，请在完成当前操作后再构建。";exit 2;fi
./script/sparkle.sh
build=$(mktemp -d "${TMPDIR%/}/StickerBridge-package-XXXXXXXX")
stage="$build/${app##*/}"
contents="$stage/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources"
cp Resources/Info.plist "$contents/Info.plist"
mkdir -p "$contents/Frameworks"
ditto --norsrc --noextattr work/sparkle/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
cp work/sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
plutil -lint Resources/*.lproj/*.strings
cp -R Resources/*.lproj "$contents/Resources/"
if [[ "$helper" == TrialWriter ]]; then
    for file in "$contents"/Resources/*.lproj/InfoPlist.strings; do
        plutil -convert binary1 "$file"
        plutil -replace CFBundleDisplayName -string StickerBridgeQA "$file"
        plutil -replace CFBundleName -string StickerBridgeQA "$file"
    done
fi
# Keep the layered icon, including its system appearances, in the asset catalog.
# Compiling into the staging bundle also produces the legacy .icns resource.
xcrun actool --compile "$contents/Resources" --app-icon AppIcon --platform macosx \
    --minimum-deployment-target "$minimum" --target-device mac --output-format human-readable-text \
    --warnings --errors --output-partial-info-plist "$build/icon.plist" "$PWD/Resources/AppIcon.icon"
for key in CFBundleIconName CFBundleIconFile; do
    [[ "$(plutil -extract "$key" raw -o - "$build/icon.plist")" == "$(plutil -extract "$key" raw -o - "$contents/Info.plist")" ]]
done
test -s "$contents/Resources/Assets.car" && test -s "$contents/Resources/AppIcon.icns"
mv "$build/icon.plist" "work/mac/$product-icon.plist"
plutil -replace CFBundleExecutable -string "$product" "$contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle" "$contents/Info.plist"
if [[ "$helper" == TrialWriter ]];then
    plutil -replace CFBundleName -string 贴纸桥验收 "$contents/Info.plist"
    plutil -replace CFBundleDisplayName -string 贴纸桥验收 "$contents/Info.plist"
    plutil -remove CFBundleDocumentTypes "$contents/Info.plist"
fi
plutil -lint "$contents/Info.plist"
# Optionally use an older Swift toolchain and SDK while retaining Xcode's actool.
if [[ -n "${STICKERBRIDGE_SWIFT_DEVELOPER_DIR:-}" ]]; then
    export DEVELOPER_DIR="$STICKERBRIDGE_SWIFT_DEVELOPER_DIR"
fi
[[ "$(uname -m)" == arm64 ]] || { echo "需要 Apple Silicon Mac。"; exit 1; }
./script/writer.sh ${trial[@]+"${trial[@]}"}
cp work/mac/native/"$helper" "$contents/Helpers/"
mkdir -p "work/mac/$product-strings"
flags=(-emit-localized-strings -emit-localized-strings-path "work/mac/$product-strings" -target arm64-apple-macosx"$minimum" -module-cache-path "$PWD/work/mac/cache" -swift-version 5)
xcrun swiftc "${flags[@]}" -F "$contents/Frameworks" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -whole-module-optimization -parse-as-library \
    Sources/App/*.swift Sources/Models/*.swift Sources/Services/*.swift Sources/Views/*.swift Sources/Stores/*.swift \
    ${extra[@]+"${extra[@]}"} -o "$contents/MacOS/$product"
if [[ "$helper" == StickerWriter ]]; then
    /usr/bin/python3 script/check_localizations.py "work/mac/$product-strings" work/mac/native/strings
fi
codesign --force --sign - --timestamp=none "$stage"
codesign --verify --strict --deep "$stage"
if [[ "$helper" == StickerWriter ]]; then
    mkdir -p "$release"
    /usr/bin/python3 script/archive_app.py "$stage" "$build/贴纸桥.zip"
    # Keep a previous signature and its archive together. Never leave a
    # stale appcast next to a newly built ZIP, even for the same version.
    if [[ -e "$release/appcast.xml" || -e "$release/SHA256SUMS.txt" ]]; then
        previous=$(mktemp -d "$PWD/work/mac/previous-release-XXXXXXXX")
        for asset in appcast.xml SHA256SUMS.txt "StickerBridge-$version-arm64.zip"; do
            if [[ -f "$release/$asset" ]]; then mv "$release/$asset" "$previous/"; fi
        done
    fi
    mv "$build/贴纸桥.zip" "$release/StickerBridge-$version-arm64.zip"
fi
if [[ -e "$app" ]];then
    [[ ! -L "$app" && -f "$app/Contents/Info.plist" && "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$bundle" ]] || { echo "同名目录不是本工具，已停止。";exit 2; }
    old=$(mktemp -d "$PWD/work/mac/replaced-XXXXXXXX")
    mv "$app" "$old/previous.app"
fi
mv "$stage" "$app"
rmdir "$build"
if xattr -p com.apple.FinderInfo "$app" >/dev/null 2>&1; then
    xattr -d com.apple.FinderInfo "$app"
fi
codesign --verify --deep "$app"
echo "已构建 $app"
case "$mode" in
    --build-only|--build-gallery) exit 0;;
    --debug) exec xcrun lldb "$app/Contents/MacOS/$product";;
    --gallery) exec ./script/gallery.sh;;
    *) /usr/bin/open -n "$app";;
esac
case "$mode" in
    --verify) for n in {1..35};do if our_pid >/dev/null;then sleep 1; our_pid;exit 0;fi; sleep 0.2;done;exit 1;;
    --logs) exec /usr/bin/log stream --info --predicate "process == \"$product\"";;
    --telemetry) exec /usr/bin/log stream --info --predicate "subsystem == \"$bundle\"";;
esac
