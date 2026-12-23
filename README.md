# Talky

[![macOS build](https://github.com/ryke-ai/talky/actions/workflows/ci.yml/badge.svg)](https://github.com/ryke-ai/talky/actions/workflows/ci.yml) · [Download](https://github.com/ryke-ai/talky/releases/latest) · [Feature backlog](https://github.com/ryke-ai/talky/issues?q=is%3Aissue%20is%3Aopen%20label%3Aenhancement)

Local dictation for Apple silicon Macs. Hold **Fn** in a text field, speak, then release. Or tap Fn twice to record hands-free and press it once to finish. Escape discards a recording. Talky closes the small level meter immediately and transcribes on the Mac. It pastes the result with ⌘V into the app in front and then puts back what was on the clipboard.

A personal dictionary fixes names and technical terms, and Talky suggests new ones from your corrections. It can also start at login, pause media while you dictate, insert the last dictation again and tell you about new versions.

Requires macOS 14 or newer. The interface is in German. Speech recognition supports automatic language detection and manual language selection.

## Install

Choose the DMG for drag-and-drop installation or the PKG to install in /Applications. Quit earlier versions and keep a single installed copy. Download SHA256SUMS alongside the package and compare the output of `shasum -a 256 Talky-*.dmg` or `shasum -a 256 Talky-*.pkg` with its entry.

The public build is ad hoc signed. The installer is unsigned and the packages are not notarized. Gatekeeper may prevent opening them. Building locally is another option.

## First run

1. Open **Talky → Modelle**. Download a model and check the **Aktiv** label. Cohere Transcribe 2 Nano needs about 528 MB. The full model uses about 2.35 GB. Existing compatible T3 models are discovered automatically.
2. Under **Diktieren**, grant microphone access. Set the Globe key action to **Do Nothing** in macOS Keyboard settings if Fn opens another feature.
3. For automatic insertion, click **Aktivieren**. macOS controls permission to send keystrokes to other apps. This permission can allow more than paste. Talky uses it to send ⌘V, to press play/pause if **Medien beim Diktieren pausieren** is on, and to read the text field it pasted into if **Wörter aus Korrekturen vorschlagen** is on. Restart Talky if macOS still reports access as unavailable after approval.
4. Focus an editable field, hold Fn and speak. For longer dictation, tap Fn twice and press it again when done. If the destination changed or paste is unavailable, the text is on the clipboard. Talky cannot confirm that another app accepted the paste. Use **Verlauf** to recover a saved transcript.

## Dictionary and learning

Add names and terms under **Wörterbuch**, optionally with the spelling Talky should replace. Talky applies these rules to every dictation, fixes the casing of listed words and corrects near misses that are no ordinary German or English word. Models that support custom vocabulary also receive the list.

With **Wörter aus Korrekturen vorschlagen** on, Talky watches the field it pasted into for up to 90 seconds while that app stays in front. If you fix the spelling of a name or term there, Talky suggests it: the overlay names the word, and the menu bar and **Wörterbuch** list it until you accept or dismiss it. Nothing changes your dictations before you accept. Replacing one ordinary lowercase word with another is treated as rewording and is not suggested. Password fields are skipped and the text is held in memory only.

## Privacy and storage

- Speech runs locally. Model downloads contact Hugging Face and are checked against the pinned file size and SHA-256 digest in [Models.json](Resources/Models.json). Models have their own licensing terms. Check each repository before use.
- Audio is temporarily written to a WAV file and removed after processing or cancellation. A crash may leave a temporary file.
- A dictation is on the system clipboard until it has been pasted. Talky then restores the previous content unless **Zwischenablage wiederherstellen** is off or pasting was not possible. Talky marks the text as transient, but clipboard managers and Universal Clipboard may still retain or sync it. Avoid dictating secrets.
- Once a day Talky asks the GitHub API for the newest release. It sends no data about you and never installs anything itself. Turn this off under **Allgemein**.
- The dictionary and usage counts (words, dictations, speaking time) are stored in local user preferences.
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
