#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build.noindex
archive=.build.noindex/transcribe-0.6.0.tgz
digest=d55dee6c7b9fcf7e3389476c85e3d3bc127b3dcdbae6ea8fef2a2b5415060052
if [[ ! -f "$archive" ]]; then
    curl -fsSL --retry 3 'https://registry.npmjs.org/@transcribe-cpp/darwin-arm64-metal/-/darwin-arm64-metal-0.6.0.tgz' -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
app=.build.noindex/Talky.app
dest="$app/Contents"
lib=.build.noindex/vendor/package
rm -rf "$app" .build.noindex/vendor
mkdir -p .build.noindex/vendor "$dest"/{MacOS,Frameworks,Resources}
tar -xzf "$archive" -C .build.noindex/vendor
grep -q bbf5386cbd965136 "$lib/contract.json"
cp "$lib"/*.dylib "$dest/Frameworks/"
cp -R "$lib/licenses" "$dest/Resources/"
cp Resources/Models.json "$dest/Resources/"
cp Resources/Info.plist "$dest/"
swift tools/icon.swift
iconutil -c icns .build.noindex/Talky.iconset -o "$dest/Resources/Talky.icns"
swiftc -swift-version 5 -O -target arm64-apple-macos14.0 -file-prefix-map "$PWD"=. \
    -import-objc-header include/transcribe.h -L "$dest/Frameworks" -ltranscribe \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks Sources/Talky/*.swift -o "$dest/MacOS/Talky"
identity=${SIGN_IDENTITY:--}
flags=()
if [[ "$identity" == "Developer ID Application:"* ]]; then
    flags+=(--options runtime --timestamp)
fi
for item in "$dest"/Frameworks/*.dylib "$app"; do
    codesign --force --sign "$identity" ${flags[@]+"${flags[@]}"} "$item"
done
codesign --verify --deep --strict "$app"
