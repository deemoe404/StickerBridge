#!/bin/bash
set -euo pipefail
if [[ $# != 1 || ! -f "$1" ]];then echo "用法 ./script/extract-copy.sh 一份备份.sbb2";exit 2;fi
case "$1" in /*) input="$1";; *) input="$PWD/$1";;esac
cd "$(dirname "$0")/.."
umask 077
mkdir -p work/mac/cache
xcrun swiftc -module-cache-path "$PWD/work/mac/cache" -swift-version 5 Sources/Models/*.swift Sources/Writer/{Inventory,Recovery}.swift Sources/Rescue/main.swift -o work/mac/StickerRescue
exec work/mac/StickerRescue --extract-copy "$input"
