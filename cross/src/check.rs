//! Checks that run in the built binary, on the machine it was built for.
use crate::{app::VERSION, audio, catalog, config::{self, Config}, keys::Key, platform, speech::{self, Speech}, tray};
use std::{fs, sync::atomic::{AtomicBool, AtomicU64}, thread, time::{Duration, Instant}};

/// Proves that the runtime loads, matches the header and finds a device to compute on.
/// With `desktop`, also reads and sends keys, uses the clipboard and shows the tray icon.
pub fn smoke(desktop: bool) -> Result<(), String> {
    let catalog = catalog::catalog();
    if !catalog.iter().any(|model| model.file == catalog::PRIMARY) {
        return Err("catalog lacks the primary model".into());
    }
    println!("Talky {VERSION}, runtime {} ({}), {} models in the catalog", speech::version(), env!("TALKY_RUNTIME"), catalog.len());
    if !speech::sizes() {
        return Err("struct sizes differ from the runtime".into());
    }
    let (devices, vulkan) = speech::backends()?;
    if devices < 1 {
        return Err("no compute device".into());
    }
    println!("{devices} compute device(s), Vulkan {}", if vulkan { "available" } else { "not available, using the CPU" });
    println!("config {}, data {}", config::file().display(), config::data().display());
    println!("microphone {}", audio::microphone().unwrap_or("none".into()));
    serde_json::to_string(&Config::default()).map_err(|error| error.to_string())?;
    match platform::limit() {
        Some(limit) if desktop => return Err(limit.into()),
        Some(limit) => println!("keys and paste unavailable: {limit}"),
        None => println!("keys and paste available"),
    }
    if desktop {
        self::desktop()?;
    }
    println!("Catalog, runtime and native backend OK");
    Ok(())
}

fn desktop() -> Result<(), String> {
    // A sent key must show up in the state that the hold-to-talk loop polls.
    for (key, name, _) in Key::CHOICES {
        let mut seen = Vec::new();
        for down in [true, false] {
            platform::send(key, down);
            thread::sleep(Duration::from_millis(150));
            seen.push(platform::down(key));
        }
        if seen != [true, false] {
            return Err(format!("key {name} was sent but read as {seen:?}"));
        }
    }
    println!("keys sent and read: {}", Key::CHOICES.map(|choice| choice.1).join(", "));
    let mut board = arboard::Clipboard::new().map_err(|error| format!("clipboard: {error}"))?;
    board.set_text("Talky Probe äöü").map_err(|error| format!("clipboard: {error}"))?;
    if board.get_text().map_err(|error| format!("clipboard: {error}"))? != "Talky Probe äöü" {
        return Err("clipboard returned other text".into());
    }
    println!("clipboard written and read, window in front {:#x}", platform::foreground());
    // The tray icon needs a notification area on Windows and a session bus on Linux.
    let icon = tray::build()?;
    icon.set_menu(Some(Box::new(tray::menu(&[tray::Item::new("quit", "Talky beenden"), tray::Item::Separator, tray::Item::check("clean", "Füllwörter", true)]))));
    platform::pump();
    println!("tray icon and menu created");
    Ok(())
}

/// Downloads a catalog model if needed, transcribes a WAV file and looks for the expected words.
pub fn transcribe(wav: &str, file: &str, expected: &[String]) -> Result<(), String> {
    let model = catalog::catalog().into_iter().find(|model| model.file == file).ok_or("no such model in the catalog")?;
    if !model.installed() {
        println!("downloading {} ({} MB)", model.name, model.megabytes());
        model.fetch(&AtomicBool::new(false), &AtomicU64::new(0))?;
    }
    model.verify(&model.path())?;
    println!("{} verified", model.file);
    let sound = audio::wav(&fs::read(wav).map_err(|error| error.to_string())?)?;
    let samples = sound.speech();
    println!("{:.1} s of sound at {} Hz, resampled to {} Hz", sound.samples.len() as f32 / sound.rate as f32, sound.rate, audio::RATE);
    let mut speech = Speech::new();
    let mut heard = String::new();
    let vocabulary: Vec<String> = model.takes_vocabulary().then(|| "Talky".to_string()).into_iter().collect();
    // The second run uses the warm session, as a second dictation would.
    for run in ["cold", "warm"] {
        let start = Instant::now();
        heard = speech.decode(&samples, &model.path(), "en", model.can_clean(), &vocabulary)?;
        println!("{run}: {:.1} s on {}: {heard}", start.elapsed().as_secs_f32(), speech.backend());
    }
    speech.unload();
    if speech.loaded() {
        return Err("model still loaded".into());
    }
    let lower = heard.to_lowercase();
    match expected.iter().find(|word| !lower.contains(&word.to_lowercase())) {
        Some(missing) => Err(format!("transcript lacks \"{missing}\"")),
        None => Ok(println!("Transcription OK")),
    }
}
