#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build.noindex/Talky.app
codesign --verify --deep --strict "$app"
plutil -lint "$app/Contents/Info.plist"
test "$(lipo -archs "$app/Contents/MacOS/Talky")" = arm64
test -z "$(find "$app" -name '*.gguf*')"
"$app/Contents/MacOS/Talky" --smoke-test
if [[ $# -eq 2 ]]; then
    "$app/Contents/MacOS/Talky" --self-test "$1" "$2"
fi
