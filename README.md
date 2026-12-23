# Talky

[![macOS build](https://github.com/ryke-ai/talky/actions/workflows/ci.yml/badge.svg)](https://github.com/ryke-ai/talky/actions/workflows/ci.yml) · [Download](https://github.com/ryke-ai/talky/releases/latest) · [Feature backlog](https://github.com/ryke-ai/talky/issues?q=is%3Aissue%20is%3Aopen%20label%3Aenhancement)

Local dictation for Apple silicon Macs. Hold **Fn** in a text field, speak, then release. Or tap Fn twice to record hands-free and press it once to finish. Escape discards a recording. Talky closes the small level meter immediately and transcribes on the Mac. It copies the result and can send ⌘V to the original app while it is still active.

Requires macOS 14 or newer. The interface is in German. Speech recognition supports automatic language detection and manual language selection.

## Install

Choose the DMG for drag-and-drop installation or the PKG to install in /Applications. Quit earlier versions and keep a single installed copy. Download SHA256SUMS alongside the package and compare the output of `shasum -a 256 Talky-*.dmg` or `shasum -a 256 Talky-*.pkg` with its entry.

The public build is ad hoc signed. The installer is unsigned and the packages are not notarized. Gatekeeper may prevent opening them. Building locally is another option.

## First run

1. Open **Talky → Modelle**. Download a model and check the **Aktiv** label. Cohere Transcribe 2 Nano needs about 528 MB. The full model uses about 2.35 GB. Existing compatible T3 models are discovered automatically.
2. Under **Diktieren**, grant microphone access. Set the Globe key action to **Do Nothing** in macOS Keyboard settings if Fn opens another feature.
3. For automatic insertion, click **Aktivieren**. macOS controls permission to send keystrokes to other apps. This permission can allow more than paste. Talky sends ⌘V and does not read the destination text. Restart Talky if macOS still reports access as unavailable after approval.
4. Focus an editable field, hold Fn and speak. For longer dictation, tap Fn twice and press it again when done. If the destination changed or paste is unavailable, the text is on the clipboard. Talky cannot confirm that another app accepted the paste. Use **Verlauf** to recover a saved transcript.

## Privacy and storage

- Speech runs locally. Model downloads contact Hugging Face and are checked against the pinned file size and SHA-256 digest in [Models.json](Resources/Models.json). Models have their own licensing terms. Check each repository before use.
- Audio is temporarily written to a WAV file and removed after processing or cancellation. A crash may leave a temporary file.
- Every successful dictation replaces the system clipboard. Clipboard managers and Universal Clipboard may retain or sync text. Avoid dictating secrets.
- The last 30 transcripts are stored by default in local user preferences. Disable history and clear existing entries separately in **Verlauf**.
- Downloads live in `~/Library/Application Support/Talky/Models`. Talky also checks `~/.t3/userdata/speech/models` for compatible verified files. No T3 installation is required. Unloading frees the model session without deleting its file.

## Build from source

On an Apple silicon Mac with recent Xcode Command Line Tools, run the following from the repository root.

```sh
make test
open .build.noindex/Talky.app
```

The build downloads the pinned transcribe.cpp Metal runtime from npm using curl and checks its SHA-256 digest. No Node installation is needed. The public C header and its [MIT license](include/LICENSE) come from [transcribe.cpp v0.6.0](https://github.com/handy-computer/transcribe.cpp/tree/v0.6.0). The app bundles the runtime's license notices. No speech models ship in the app.

See [maintenance and releases](docs/MAINTAINING.md) and [the changelog](CHANGELOG.md). The third-party licenses apply to their respective components. No separate license has been granted for the Talky source.
