#!/bin/bash
# Pin both the tools and framework to the same official distribution.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.1
digest=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
mkdir -p work/sparkle
cd work/sparkle
file="Sparkle-$version.tar.xz"
verify() { echo "$digest  $1" | shasum -a 256 -c -; }
if ! [[ -f "$file" ]]; then
    tmp=$(mktemp "$PWD/archive-XXXXXXXX")
    curl --proto '=https' --proto-redir '=https' -fLsS --retry 2 --max-time 1800 \
      "https://github.com/sparkle-project/Sparkle/releases/download/$version/$file" -o "$tmp"
    verify "$tmp"
    mv "$tmp" "$file"
fi
verify "$file"
tar -xf "$file" Sparkle.framework LICENSE bin
codesign --verify --strict --deep Sparkle.framework
for tool in generate_keys generate_appcast sign_update; do
    codesign --verify --strict "bin/$tool"
done
