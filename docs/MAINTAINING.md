# Maintaining Talky

## Layout

- `Sources/Talky/Talky.swift` owns recording, preferences, menu bar and the serial transcription queue. `main.swift` holds the entry point and the built-in checks.
- `Keys.swift` handles Fn, including the double tap that locks a recording, and guarded paste. `Views.swift` owns preferences and the recording overlay.
- `Lexicon.swift` holds the dictionary, its corrections and the suggestions it derives from edits in the pasted field. `Media.swift` pauses playback with the media key.
- `Recorder.swift` captures the chosen microphone into memory. `Format.swift` holds styles, snippets, list formatting and spoken corrections. Editing selected text by voice is in `Editor.swift`: the dictation model transcribes the command and the catalog model marked `edits` rewrites the text in the bundled `llama-cli` helper under `Contents/Helpers`, one process per edit. Try it with `Talky --edit-test command.wav "text"`.
- `Speech.swift` wraps the native session. `Catalog.swift` manages model discovery, verification and downloads.
- `Resources/Info.plist` holds the version, build number, bundle ID and minimum OS. Preserve the bundle ID across releases.
- `cross/` is the Windows and Linux edition, a separate Rust crate. It reads `Resources/Models.json` and the version in `Resources/Info.plist` at build time and shares no code with the Swift app. `app.rs` owns state, the tray menu and the threads for speech and clipboard. `keys.rs` is the hold and double tap logic, `platform.rs` the key, paste and window code per system, `tray.rs` the icon and menu, `check.rs` the built-in checks. `format.rs` and `lexicon.rs` are ports of their Swift namesakes with the same test cases, so change both sides together.
- `build.sh` pins the runtime and the llama.cpp release for the editing helper, each by SHA-256. Only the files `llama-cli` loads are copied. After a llama.cpp update, run the edit test, because flags and output format of `llama-cli` can change. `cross/build.rs` pins the Linux and Windows packages of the same runtime version the same way, and `cross/Cargo.lock` pins the crates. Update the tarball digest, contract header hash, upstream header and notices together. Check the upstream package integrity independently before updating.

## Local verification

Run `make test` for bundle verification, catalog checks, key state checks, dictionary checks and backend initialization. The tests never write preferences, because the built app shares them with the installed one. To see which permissions macOS grants the installed app, run `open -n -W --stdout /tmp/talky.txt /Applications/Talky.app --args --check-access`. It also records two seconds from the chosen microphone and reports how much arrived. With Cohere Transcribe 2 installed, run `./Tests/smoke.sh /path/de.wav /path/en.wav` using two short mono 16 kHz WAV files containing non-sensitive speech. Inspect the printed transcripts. The test verifies session unloading and shutdown. Test audio and logs stay out of version control.

Before shipping, check a clean first launch, model download and selection, microphone denial, Fn release, double tap to lock and Fn to finish, a single tap being discarded, Escape discarding a recording, clipboard restore, a dictionary rule, a suggestion after correcting a name and accepting it, media pause and resume, launch at login, the update notice, choosing and testing a microphone, changing its sensitivity during a test, unplugging it while recording, a snippet, a per-app style, list formatting, editing a selection with Control and Fn, paste with and without permission, switching apps during transcription, history deletion and idle unload. Confirm the meter vanishes on release. Do not record user transcripts in a bug report.

Use `make install` for a local installation. It quits Talky and writes to /Applications. For repeated development installs, set SIGN_IDENTITY to a stable local signing identity before building to reduce permission resets. Public packages use ad hoc signing by default. Never include a personal development certificate in public builds.

## Windows and Linux

`cross/package.sh` runs the unit tests, builds, packages into `.dist.noindex` and runs `talky --smoke-test` from a freshly unpacked copy. It works on Linux and on Windows in Git Bash with 7-Zip. On a Mac, `cargo test` in `cross/` runs the shared logic against the macOS runtime, but there is no tray app to start. `cross/ci.sh` is what the hosted runners add: `--smoke-test --desktop` sends each offered key and reads it back, round-trips the clipboard and creates the tray icon, on Linux inside Xvfb. Then `--self-test` downloads Whisper Small through the app's own downloader and transcribes a sentence spoken by the system's speech synthesizer. On Linux it finally starts the tray app, holds Right Ctrl while a PulseAudio null sink plays that sentence into the default microphone, and expects the transcript in the history and the earlier clipboard text restored.

The runners have no user, and the Windows one has no microphone, so recording on Windows is only compiled. Nothing in CI looks at the tray menu or checks that another app received the paste. Before shipping, check by hand on Windows and on a Linux X11 desktop: the tray icon and every menu, a model download and cancelling one, hold to dictate, double tap to lock, a single tap being discarded, Escape, paste into an editor and a browser, clipboard restore, each key choice, a recording after unplugging the microphone, a snippet and a dictionary entry from `config.json`, a broken `config.json`, idle unload, starting a second copy, and the Wayland notice on a Wayland session.

When the runtime changes, update the three digests and the contract hash in `cross/build.rs` together with `build.sh`. Update crates with `cargo update` in `cross/` and commit `Cargo.lock`.

## Releases

1. Update both version fields in Resources/Info.plist. Use a three-part release version and increment the numeric build. Add docs/releases/X.Y.Z.md and link it from CHANGELOG.md.
2. Run `make package`. Verify the DMG and expanded PKG checks and inspect the three files under .dist.noindex. Test on a clean Mac when available. The Windows and Linux packages take their version from the same Info.plist.
3. Merge to main and check the build workflow, which covers macOS, Windows and Linux. Create an annotated tag `git tag -a vX.Y.Z -m "Talky X.Y.Z"` and push it with `git push origin vX.Y.Z`.
4. The tag workflow verifies the version, builds the DMG and PKG on macOS, the zip on Windows and the tar.gz on Linux, and creates a draft GitHub release with these four files and one SHA256SUMS that covers them all. Compare the draft notes and checksums, then publish. If hosted runners are unavailable, run `make package` from the exact tag, and `cross/package.sh` on Windows and Linux. Collect the four packages in one folder, write the list with `shasum -a 256 Talky-* > SHA256SUMS` and use `gh release create vX.Y.Z --verify-tag --draft --notes-file docs/releases/X.Y.Z.md Talky-* SHA256SUMS`.
5. Download the published assets into an empty directory and run `shasum -a 256 -c SHA256SUMS`. Never replace a published tag. Ship a patch release for corrections.

Run `make clean` to remove generated artifacts. This leaves the installed app, preferences and models alone.
