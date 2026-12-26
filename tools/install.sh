#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dest="/Applications/Talky.app"
codesign --verify --deep --strict .build.noindex/Talky.app
swift -e 'import AppKit
for app in NSRunningApplication.runningApplications(withBundleIdentifier:"local.talky.dictation") {
    guard app.terminate() else { exit(1) }
    for _ in 0..<100 where !app.isTerminated { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1)) }
    if !app.isTerminated { exit(1) }
}'
# Replace the bundle: a file that an older version left behind breaks the signature.
rm -rf "$dest"
ditto .build.noindex/Talky.app "$dest"
codesign --verify --deep --strict "$dest"
touch "$dest"
open "$dest"
