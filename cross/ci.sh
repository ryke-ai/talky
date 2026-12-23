#!/bin/bash
# What the hosted runners do: package, then use the packaged app as far as a machine without a user can.
set -euo pipefail
cd "$(dirname "$0")"
text="The quick brown fox jumps over the lazy dog."
model=whisper-small-Q8_0.gguf
if [[ "$(uname -s)" == Linux ]]; then
    sudo apt-get update -qq
    sudo apt-get install -y -qq libasound2-dev dbus xvfb espeak-ng pulseaudio xdotool xclip
    ./package.sh
    app=$(echo "$PWD"/target/unpacked/*/talky)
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
"$app" --self-test target/clip.wav "$model" quick brown fox
[[ "$(uname -s)" == Linux ]] || exit 0

# One whole dictation in the tray app: hold the key while a virtual microphone plays the clip,
# then find the transcript in the history and the earlier text back on the clipboard.
mkdir -p ~/.config/talky
echo "{\"model\": \"$model\", \"language\": \"en\"}" > ~/.config/talky/config.json
history=~/.local/share/talky/history.json
rm -f "$history"
APP=$app HISTORY=$history dbus-run-session -- xvfb-run -a bash -eu <<'SESSION'
pulseaudio --start --exit-idle-time=-1
pactl load-module module-null-sink sink_name=talky > /dev/null
pactl set-default-sink talky
pactl set-default-source talky.monitor
printf before | xclip -selection clipboard
"$APP" &
trap 'kill $!' EXIT
sleep 2
xdotool keydown Control_R
sleep 0.5
paplay target/clip.wav
sleep 0.5
xdotool keyup Control_R
for _ in $(seq 60); do
    if grep -qi "quick brown fox" "$HISTORY" 2> /dev/null; then break; fi
    sleep 1
done
cat "$HISTORY" ~/.local/share/talky/talky.log 2> /dev/null || true
grep -qi "quick brown fox" "$HISTORY"
sleep 2
test "$(xclip -o -selection clipboard)" = before
echo "Dictation from key to history OK"
SESSION
