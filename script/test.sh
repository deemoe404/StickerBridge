#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p work/mac/cache
flags=(-target arm64-apple-macosx27.0 -module-cache-path "$PWD/work/mac/cache" -swift-version 5)
./script/icon-previews.sh
./script/writer.sh --trial
xcrun swiftc "${flags[@]}" -D BRIDGE_TESTING Sources/Models/*.swift Sources/Services/{Scanner,Renderer,Exports,WriterClient,BatchImport}.swift Tests/Checks.swift Tests/AnimationChecks.swift Tests/WorkflowChecks.swift -o work/mac/checks
work/mac/checks
xcrun swiftc "${flags[@]}" Sources/Models/*.swift Sources/Writer/{Inventory,Recovery}.swift Tests/RecoveryTrial.swift -o work/mac/recovery-check
work/mac/recovery-check
