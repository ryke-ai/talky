# Changelog

## [1.12.0](docs/releases/1.12.0.md)

Removed editing selected text by voice, together with the Gemma 4 E2B model and the bundled llama.cpp helper.

## [1.11.0](docs/releases/1.11.0.md)

Editing by voice now uses the dictation model for the command and Gemma 4 E2B, loaded only for the change, to rewrite the text. Voxtral is no longer used.

## [1.10.1](docs/releases/1.10.1.md)

Editing by voice rewrites the selected text instead of answering it, keeps its language, and no longer swaps models in memory.

## [1.10.0](docs/releases/1.10.0.md)

Added a Windows and Linux edition, redesigned the Mac settings window, menu and icon, and moved editing by voice to the local Voxtral model.

## [1.9.1](docs/releases/1.9.1.md)

Added a microphone sensitivity setting.

## [1.9.0](docs/releases/1.9.0.md)

Added microphone selection with a test, spoken snippets, writing styles per app, optional formatting of lists and spoken corrections, and editing selected text by voice. Audio is no longer written to disk.

## [1.8.0](docs/releases/1.8.0.md)

Added a personal dictionary that suggests words from your corrections, clipboard restore, launch at login, sounds for hands-free dictation, media pause, inserting the last dictation again, update notices and usage statistics.

## [1.7.1](docs/releases/1.7.1.md)

Press Escape while recording to discard the dictation.

## [1.7.0](docs/releases/1.7.0.md)

Added hands-free dictation: tap Fn twice to lock the recording and press Fn once to finish. Reorganised and trimmed the source.

## [1.6.2](docs/releases/1.6.2.md)

Fixed unintended recording when pressing arrow keys on external keyboards. Added regression checks for all four arrows and Fn.

## [1.6.1](docs/releases/1.6.1.md)

First standalone public build with verified runtime downloads, first-run model selection and macOS distribution packages.
