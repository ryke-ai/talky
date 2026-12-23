# Talky

[![Build](https://github.com/ryke-ai/talky/actions/workflows/ci.yml/badge.svg)](https://github.com/ryke-ai/talky/actions/workflows/ci.yml) · [Download](https://github.com/ryke-ai/talky/releases/latest) · [Feature backlog](https://github.com/ryke-ai/talky/issues?q=is%3Aissue%20is%3Aopen%20label%3Aenhancement)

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

This needs the Gemma 4 E2B model, a 2.8 GB download under **Modelle**. Your dictation model writes down the command, then Gemma rewrites the text, in about a second on a recent Mac. Gemma runs in a bundled llama.cpp helper that starts for this one answer and exits, so it leaves memory right away, and the dictation model makes room for it first: only one model is in memory at a time. Nothing leaves the Mac. Without the model, the shortcut opens the model list and regular dictation is unaffected. The window shows the command as Talky understood it. An answer that only repeats the command, or in which the model talks about itself, is discarded with a short notice. The selection is read through the same macOS permission as automatic insertion, with ⌘C as a fallback that restores the clipboard afterwards. Check the result before you accept it: a small model can drop or invent details.

## Windows and Linux

A smaller edition runs in the system tray on Windows x64 and Linux x64. It shares the model catalog and the speech runtime with the Mac app and has no settings window: everything is in the tray menu, which is in German, and in one settings file.

Hold **Right Ctrl**, speak, then release. Tap it twice to record hands-free and press it once to finish. A single short tap is discarded and Escape discards a recording. Talky puts the text on the clipboard, sends Ctrl+V to the window in front and then puts back the text that was on the clipboard. The tray icon is blue when idle, red while recording and amber while transcribing.

1. Download `Talky-<version>-windows-x64.zip` or `Talky-<version>-linux-x64.tar.gz` and compare it with SHA256SUMS. Unpack it anywhere and keep the files together, because the app loads its libraries from its own folder. Start `talky.exe` or `./talky`. Nothing is installed and nothing starts at login unless you set that up yourself. On Linux, `talky.desktop` is included for your application menu or autostart folder. It expects `talky` on your PATH, and a symbolic link to the unpacked file is enough.
2. Open the tray menu and choose a model under **Modell**. It is downloaded, checked against the catalog and selected.
3. The menu also sets the language, the key (Right Ctrl, Right Shift, Right Alt, Pause or F9), how text is inserted, the style, and has the last ten dictations to copy again.

| | Windows | Linux |
| --- | --- | --- |
| Settings | `%APPDATA%\Talky\config.json` | `~/.config/talky/config.json` |
| Models, history, log | `%LOCALAPPDATA%\Talky` | `~/.local/share/talky` |

The settings file is read again whenever it changes. Dictionary entries and snippets are edited there:

```json
"terms": [{ "word": "Talky", "heard": ["Talkie", "Torky"] }],
"snippets": [{ "trigger": "meine Signatur", "text": "Viele Grüße\nAlex" }]
```

Known limits:

- **Linux needs an X11 session.** On Wayland an app can neither watch a key in other windows nor send a paste to them, so Talky does not try. It says so in the menu, records from the menu instead and leaves the text on the clipboard. Whether the clipboard reaches Wayland apps depends on the compositor and is untested.
- The tray icon on Linux uses the StatusNotifierItem protocol. KDE, Xfce, Cinnamon and others show it. GNOME needs the AppIndicator extension. Without a tray, the key still works.
- Linux terminals paste with Ctrl+Shift+V. Choose that under **Einfügen** while you dictate into one.
- Windows does not let Talky paste into apps that run as administrator. The text stays on the clipboard.
- The key is read, not captured, so the app in front sees it too. The offered keys do nothing on their own. On German keyboards Right Alt is Alt Gr.
- Only clipboard text is put back. A copied image or file is replaced by the dictation.
- The runtime uses a Vulkan GPU when the system has a working driver and the CPU otherwise. Windows needs the Microsoft Visual C++ 2015–2022 runtime, which most systems have. The Linux build is made on Ubuntu 24.04 and needs a glibc at least that new, plus ALSA.
- Not in this edition: the settings window, level meter and sounds, microphone choice and sensitivity (the system default is used), per-app styles, suggestions from corrections, near-miss dictionary matches, editing by voice, media pause, start at login and update notices. Whisper models do not receive the dictionary as a word list.
- The packages are unsigned. Windows SmartScreen may ask before the first start.
- The `licenses` folder in each package holds the notices of the speech runtime and of every Rust crate built into the app.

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

The build downloads the pinned transcribe.cpp Metal runtime from npm using curl and checks its SHA-256 digest. No Node installation is needed. The public C header and its [MIT license](include/LICENSE) come from [transcribe.cpp v0.6.0](https://github.com/handy-computer/transcribe.cpp/tree/v0.6.0). The app also bundles a pinned [llama.cpp](https://github.com/ggml-org/llama.cpp) build for editing by voice, downloaded from its GitHub release and checked the same way. The app bundles the license notices of both. No speech models ship in the app.

The Windows and Linux edition is a Rust crate in `cross/`. With Rust installed, `cross/package.sh` tests, builds and packages it on Linux, or on Windows from Git Bash. On Linux it needs the ALSA headers (`libasound2-dev`).

See [maintenance and releases](docs/MAINTAINING.md) and [the changelog](CHANGELOG.md). The third-party licenses apply to their respective components. No separate license has been granted for the Talky source.
