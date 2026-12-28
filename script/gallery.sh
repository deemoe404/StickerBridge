#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
language="${1:-zh-Hans}"
case "$language" in zh-Hans|zh-Hant|en) ;; *) exit 2 ;; esac
app="$PWD/work/StickieQA.app"
test -f "$app/Contents/Helpers/TrialWriter" && test ! -e "$app/Contents/Helpers/StickerWriter"
run=$(mktemp -d "${TMPDIR%/}/StickerBridge-UI-XXXXXXXX")
out="$run/work/qa"
mkdir -p "$out/local/周末表情"
if [[ -f outputs/70EF457F.gif && -f outputs/电脑前流泪.png && -f outputs/好的-迪莫的日常-300.png && -f work/qa/input/Emoji/marketface/json/246968.jtmp ]]; then
    mkdir -p "$run/outputs"
    cp outputs/70EF457F.gif "$out/local/周末表情/小蓝猫.jpg"
    cp outputs/电脑前流泪.png "$out/local/周末表情/"
    mkdir -p "$out/input/Emoji/marketface/json" "$out/input/Emoji/marketface/246968"
    cp work/qa/input/Emoji/marketface/json/246968.jtmp "$out/input/Emoji/marketface/json/"
    cp work/qa/input/Emoji/marketface/246968/*.png "$out/input/Emoji/marketface/246968/"
    cp outputs/电脑前流泪.png "$run/outputs/"
    cp outputs/好的-迪莫的日常-300.png "$out/target.png"
    if [[ -d work/qa/input/Emoji/marketface/10374 ]];then
        demo="$out/legacy/Emoji/marketface"
        mkdir -p "$demo/10374" "$demo/json"
        cp work/qa/input/Emoji/marketface/10374/*_thu.png "$demo/10374/"
        cp work/qa/input/Emoji/marketface/json/10374.jtmp "$demo/json/"
    fi
else
    echo "Generating independent offline fixtures"
    xcrun swift -module-cache-path "$PWD/work/mac/cache" script/SampleLibrary.swift "$run"
fi
mkdir -p work/qa/shots
ditto --noextattr --norsrc "$app" "$run/StickieQA.app"
codesign --verify --strict --deep "$run/StickieQA.app"
echo "Starting isolated UI check"
domain=$(/usr/bin/uuidgen)
for phase in capture restore; do
    open -n "$run/StickieQA.app" --args -AppleLanguages "($language)" --capture "$run" --trial-domain "$domain" --phase "$phase"
    for n in {1..150};do
        if [[ -e "$out/$phase.txt" ]]; then
            if grep -qE '^complete$|^error:' "$out/$phase.txt"; then break; fi
        fi
        sleep 1
    done
    if [[ "$phase" == capture ]];then : > work/qa/latest.txt;fi
    if [[ -e "$out/$phase.txt" ]]; then
        cat "$out/$phase.txt" | tee -a work/qa/latest.txt
        echo | tee -a work/qa/latest.txt
        if compgen -G "$out/shots/*.png" >/dev/null;then cp "$out/shots/"*.png work/qa/shots/;fi
        if grep -q '^complete$' "$out/$phase.txt" && grep -qx "locale $language" "$out/$phase.txt";then continue;fi
        if grep -q '^error:' "$out/$phase.txt";then echo "Window check failed in $phase. Check $run"; exit 1;fi
    fi
    echo "Test did not finish in time. Check $run"
    exit 1
done
    /usr/bin/python3 - "$run" <<'PY'
import sys,pathlib,tempfile,shutil
root=pathlib.Path(sys.argv[1])
if not root.is_symlink() and root.resolve().parent==pathlib.Path(tempfile.gettempdir()).resolve() and root.name.startswith("StickerBridge-UI-"):
    shutil.rmtree(root)
PY
