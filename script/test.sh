#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - Resources/Info.plist)
umask 077
mkdir -p work/mac/cache
flags=(-target arm64-apple-macosx"$minimum" -module-cache-path "$PWD/work/mac/cache" -swift-version 5)
./script/icon-previews.sh
if [[ -n "${STICKERBRIDGE_SWIFT_DEVELOPER_DIR:-}" ]]; then
    export DEVELOPER_DIR="$STICKERBRIDGE_SWIFT_DEVELOPER_DIR"
fi
./script/writer.sh --trial
xcrun swiftc "${flags[@]}" -D BRIDGE_TESTING Sources/Models/*.swift Sources/Services/{Scanner,WeChatEmoji,Renderer,Exports,WriterClient,BatchImport}.swift Tests/Checks.swift Tests/AnimationChecks.swift Tests/WorkflowChecks.swift -o work/mac/checks
work/mac/checks
xcrun swiftc "${flags[@]}" Sources/Models/*.swift Sources/Writer/{Inventory,Recovery}.swift Tests/RecoveryTrial.swift -o work/mac/recovery-check
work/mac/recovery-check
