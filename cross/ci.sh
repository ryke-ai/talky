#!/bin/bash
# What the hosted runners do: package, then use the packaged app as far as a machine without a user can.
set -euo pipefail
cd "$(dirname "$0")"
text="The quick brown fox jumps over the lazy dog."
if [[ "$(uname -s)" == Linux ]]; then
    sudo apt-get update -qq
    sudo apt-get install -y -qq libasound2-dev dbus xvfb espeak-ng
    ./package.sh
    app=$(echo target/unpacked/*/talky)
    # Keys, clipboard and tray icon need a display and a session bus.
    dbus-run-session -- xvfb-run -a "$app" --smoke-test --desktop
    espeak-ng -v en-us -s 140 -w target/clip.wav "$text"
else
    ./package.sh
    app=$(echo target/unpacked/*/talky.exe)
    "$app" --smoke-test --desktop
    powershell -NoProfile -Command "Add-Type -AssemblyName System.Speech; \$voice = New-Object System.Speech.Synthesis.SpeechSynthesizer; \$voice.SetOutputToWaveFile('target\\clip.wav', (New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(22050, 'Sixteen', 'Mono'))); \$voice.Speak('$text'); \$voice.Dispose()"
fi
# Real speech recognition with the smallest catalog model, downloaded and verified by the app itself.
"$app" --self-test target/clip.wav whisper-small-Q8_0.gguf quick brown fox
