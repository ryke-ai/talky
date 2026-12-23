# Maintaining Talky

## Layout

- `Sources/Talky/Talky.swift` owns recording, preferences, menu bar and the serial transcription queue. `main.swift` holds the entry point and the built-in checks.
- `Keys.swift` handles Fn, including the double tap that locks a recording, and guarded paste. `Views.swift` owns preferences and the recording overlay.
- `Lexicon.swift` holds the dictionary, its corrections and the suggestions it derives from edits in the pasted field. `Media.swift` pauses playback with the media key.
- `Recorder.swift` captures the chosen microphone into memory. `Format.swift` holds styles, snippets, list formatting and spoken corrections. Editing selected text by voice is an instruct run on a catalog model marked `edits`, in `Speech.swift`. Try it with `Talky --edit-test instruction.wav "text"`.
- `Speech.swift` wraps the native session. `Catalog.swift` manages model discovery, verification and downloads.
- `Resources/Info.plist` holds the version, build number, bundle ID and minimum OS. Preserve the bundle ID across releases.
- `build.sh` pins the runtime. Update the tarball digest, contract header hash, upstream header and notices together. Check the upstream package integrity independently before updating.

## Local verification

Run `make test` for bundle verification, catalog checks, key state checks, dictionary checks and backend initialization. The tests never write preferences, because the built app shares them with the installed one. To see which permissions macOS grants the installed app, run `open -n -W --stdout /tmp/talky.txt /Applications/Talky.app --args --check-access`. It also records two seconds from the chosen microphone and reports how much arrived. With Cohere Transcribe 2 installed, run `./Tests/smoke.sh /path/de.wav /path/en.wav` using two short mono 16 kHz WAV files containing non-sensitive speech. Inspect the printed transcripts. The test verifies session unloading and shutdown. Test audio and logs stay out of version control.

Before shipping, check a clean first launch, model download and selection, microphone denial, Fn release, double tap to lock and Fn to finish, a single tap being discarded, Escape discarding a recording, clipboard restore, a dictionary rule, a suggestion after correcting a name and accepting it, media pause and resume, launch at login, the update notice, choosing and testing a microphone, changing its sensitivity during a test, unplugging it while recording, a snippet, a per-app style, list formatting, editing a selection with Control and Fn, paste with and without permission, switching apps during transcription, history deletion and idle unload. Confirm the meter vanishes on release. Do not record user transcripts in a bug report.

Use `make install` for a local installation. It quits Talky and writes to /Applications. For repeated development installs, set SIGN_IDENTITY to a stable local signing identity before building to reduce permission resets. Public packages use ad hoc signing by default. Never include a personal development certificate in public builds.

## Releases

1. Update both version fields in Resources/Info.plist. Use a three-part release version and increment the numeric build. Add docs/releases/X.Y.Z.md and link it from CHANGELOG.md.
2. Run `make package`. Verify the DMG and expanded PKG checks and inspect the three files under .dist.noindex. Test on a clean Mac when available.
3. Merge to main and check the macOS workflow. Create an annotated tag `git tag -a vX.Y.Z -m "Talky X.Y.Z"` and push it with `git push origin vX.Y.Z`.
4. The tag workflow verifies the version, builds both packages, and creates a draft GitHub release. Compare the draft notes and checksums, then publish. If hosted runners are unavailable, run `make package` from the exact tag and use `gh release create vX.Y.Z --verify-tag --draft --notes-file docs/releases/X.Y.Z.md .dist.noindex/*`.
5. Download the published assets into an empty directory and run `shasum -a 256 -c SHA256SUMS`. Never replace a published tag. Ship a patch release for corrections.

Run `make clean` to remove generated artifacts. This leaves the installed app, preferences and models alone.
