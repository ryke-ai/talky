#!/bin/bash
# Tests, builds and packages Talky for the system this runs on: Linux, or Windows in Git Bash.
set -euo pipefail
cd "$(dirname "$0")"
version=$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\([^<]*\)<.*/\1/p' ../Resources/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
cargo test --release --locked
cargo build --release --locked
out=target/release
dist=$PWD/../.dist.noindex
if [[ "$(uname -s)" == Linux ]]; then name="Talky-$version-linux-x64"; else name="Talky-$version-windows-x64"; fi
stage="target/package/$name"
rm -rf target/package target/unpacked
mkdir -p "$dist" "$stage" target/unpacked
cp -R "$out/licenses" "$stage/"
test -s "$stage/licenses/crates/crates.txt"
if [[ "$(uname -s)" == Linux ]]; then
    cp "$out/talky" "$out"/*.so talky.desktop "$stage/"
    # The app finds its libraries next to itself, wherever it is unpacked.
    readelf -d "$stage/talky" | grep -q 'RUNPATH.*\$ORIGIN'
    tar -czf "$dist/$name.tar.gz" -C target/package "$name"
    tar -xzf "$dist/$name.tar.gz" -C target/unpacked
else
    cp "$out/talky.exe" "$out"/*.dll "$stage/"
    rm -f "$dist/$name.zip"
    (cd target/package && 7z a -bso0 -tzip "$dist/$name.zip" "$name")
    7z x -bso0 -otarget/unpacked "$dist/$name.zip"
fi
test -z "$(find "$stage" -name '*.gguf*')"
# Try the copy a user would unpack, away from the build folder.
"target/unpacked/$name/talky" --smoke-test
