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
# llama.cpp runs the language model that rewrites selected text, as a helper process.
llama=b13665
editor=.build.noindex/llama-$llama.tgz
if [[ ! -f "$editor" ]]; then
    curl -fsSL --retry 3 "https://github.com/ggml-org/llama.cpp/releases/download/$llama/llama-$llama-bin-macos-arm64.tar.gz" -o "$editor.tmp"
    mv "$editor.tmp" "$editor"
fi
echo "14bbc8c4fb70ce519b6c3b6483284b8b55bf2faafe376ef278155960573b4fb7  $editor" | shasum -a 256 -c -
app=.build.noindex/Talky.app
dest="$app/Contents"
lib=.build.noindex/vendor/package
rm -rf "$app" .build.noindex/vendor
mkdir -p .build.noindex/vendor "$dest"/{MacOS,Frameworks,Resources,Helpers}
tar -xzf "$archive" -C .build.noindex/vendor
tar -xzf "$editor" -C .build.noindex/vendor
# Only what llama-cli loads, under the names it asks for.
for item in llama-cli libllama-cli-impl.dylib libllama-server-impl.dylib lib{mtmd,llama-common,llama,ggml,ggml-cpu,ggml-blas,ggml-metal,ggml-rpc,ggml-base}.1.dylib; do
    cp -L ".build.noindex/vendor/llama-$llama/$item" "$dest/Helpers/"
done
grep -q bbf5386cbd965136 "$lib/contract.json"
cp "$lib"/*.dylib "$dest/Frameworks/"
cp -R "$lib/licenses" "$dest/Resources/"
cp ".build.noindex/vendor/llama-$llama/LICENSE" "$dest/Resources/licenses/LICENSE.llama"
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
for item in "$dest"/Frameworks/*.dylib "$dest"/Helpers/*.dylib "$dest/Helpers/llama-cli" "$app"; do
    codesign --force --sign "$identity" ${flags[@]+"${flags[@]}"} "$item"
done
codesign --verify --deep --strict "$app"
