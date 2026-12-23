# Talky

[![macOS build](https://github.com/ryke-ai/talky/actions/workflows/ci.yml/badge.svg)](https://github.com/ryke-ai/talky/actions/workflows/ci.yml) · [Download](https://github.com/ryke-ai/talky/releases/latest) · [Feature backlog](https://github.com/ryke-ai/talky/issues?q=is%3Aissue%20is%3Aopen%20label%3Aenhancement)

Local dictation for Apple silicon Macs. Hold **Fn** in a text field, speak, then release. Or tap Fn twice to record hands-free and press it once to finish. Escape discards a recording. Talky closes the small level meter immediately and transcribes on the Mac. It pastes the result with ⌘V into the app in front and then puts back what was on the clipboard.

A personal dictionary fixes names and technical terms, and Talky suggests new ones from your corrections. Spoken snippets expand into saved text, each app can have its own writing style, and numbered lists and spoken corrections can be formatted for you. Talky can also start at login, pause media while you dictate, insert the last dictation again and tell you about new versions.

Requires macOS 14 or newer. The interface is in German. Speech recognition supports automatic language detection and manual language selection.

## Install

Choose the DMG for drag-and-drop installation or the PKG to install in /Applications. Quit earlier versions and keep a single installed copy. Download SHA256SUMS alongside the package and compare the output of `shasum -a 256 Talky-*.dmg` or `shasum -a 256 Talky-*.pkg` with its entry.

The public build is ad hoc signed. The installer is unsigned and the packages are not notarized. Gatekeeper may prevent opening them. Building locally is another option.

## First run

1. Open **Talky → Modelle**. Download a model and check the **Aktiv** label. Cohere Transcribe 2 Nano needs about 528 MB. The full model uses about 2.35 GB. Existing compatible T3 models are discovered automatically.
2. Under **Diktieren**, grant microphone access. Set the Globe key action to **Do Nothing** in macOS Keyboard settings if Fn opens another feature.
3. For automatic insertion, click **Aktivieren**. macOS controls permission to send keystrokes to other apps. This permission can allow more than paste. Talky uses it to send ⌘V, to press play/pause if **Medien beim Diktieren pausieren** is on, to read the selection for editing by voice, and to read the text field it pasted into if **Wörter aus Korrekturen vorschlagen** is on. Restart Talky if macOS still reports access as unavailable after approval.
4. Focus an editable field, hold Fn and speak. For longer dictation, tap Fn twice and press it again when done. If the destination changed or paste is unavailable, the text is on the clipboard. Talky cannot confirm that another app accepted the paste. Use **Verlauf** to recover a saved transcript.

## Dictionary and learning

Add names and terms under **Wörterbuch**, optionally with the spelling Talky should replace. Talky applies these rules to every dictation, fixes the casing of listed words and corrects near misses that are no ordinary German or English word. Models that support custom vocabulary also receive the list.

With **Wörter aus Korrekturen vorschlagen** on, Talky watches the field it pasted into for up to 90 seconds while that app stays in front. If you fix the spelling of a name or term there, Talky suggests it: the overlay names the word, and the menu bar and **Wörterbuch** list it until you accept or dismiss it. Nothing changes your dictations before you accept. Replacing one ordinary lowercase word with another is treated as rewording and is not suggested. Password fields are skipped and the text is held in memory only.

## Snippets, styles and formatting

- **Textbausteine** maps a spoken trigger to saved text, which may span several lines. Say the trigger alone or inside a sentence. Triggers match whole words, ignoring case and punctuation, and the longest trigger wins. They are matched after the dictionary has corrected the dictation, and the inserted text is never scanned again, so one snippet cannot set off another. Snippets are plain text and are never run.
- **Stil** sets a default style and a different one per app: as spoken, formal, casual or all lowercase. The style follows the app the text is pasted into, identified by its bundle ID. Talky does not look at window contents for this.
- **Listen und Korrekturen erkennen** is off by default. When on, "erstens …, zweitens …" or "number one …, number two …" becomes a numbered list, "Dienstag, nein, Mittwoch" becomes "Mittwoch", and "streich das" or "scratch that" removes the last sentence. The rules are fixed, local and deliberately cautious, so some corrections stay as spoken. Leave it off for literal dictation.

## Editing by voice

Select text, hold **Control and Fn**, and say what to change, for example "kürze das" or "make this more formal". Talky shows the result and replaces the selection only after you press Return. Escape cancels. The menu bar has the same command.

This needs the Voxtral Mini 3B model, a 3 GB download under **Modelle**. It runs in the same local speech runtime as dictation: the model hears your instruction, reads the selected text and returns the new version in about a second on a recent Mac. Nothing leaves the Mac. Without the model, the shortcut opens the model list and regular dictation is unaffected. Talky swaps models in memory when you switch between dictating and editing, unless Voxtral is also your dictation model. The selection is read through the same macOS permission as automatic insertion, with ⌘C as a fallback that restores the clipboard afterwards. Check the result before you accept it: a small model can drop or invent details.

## Privacy and storage

- Speech runs locally. Model downloads contact Hugging Face and are checked against the pinned file size and SHA-256 digest in [Models.json](Resources/Models.json). Models have their own licensing terms. Check each repository before use.
- Audio is kept in memory while you speak and is never written to disk. You can choose the microphone and its sensitivity under **Diktieren**. Talky falls back to the system default while the chosen one is unplugged.
- A dictation is on the system clipboard until it has been pasted. Talky then restores the previous content unless **Zwischenablage wiederherstellen** is off or pasting was not possible. Talky marks the text as transient, but clipboard managers and Universal Clipboard may still retain or sync it. Avoid dictating secrets.
- Once a day Talky asks the GitHub API for the newest release. It sends no data about you and never installs anything itself. Turn this off under **Allgemein**.
- The dictionary, snippets, styles and usage counts (words, dictations, speaking time) are stored in local user preferences.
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
