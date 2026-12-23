use crate::{audio::{self, Recorder, Sound}, catalog::{self, Model}, config::{self, Config}, format::{self, Style}, keys::{Action, Key, Trigger}, lexicon, platform, speech::Speech, tray::{self, Item, State, View}};
use std::{fs, path::PathBuf, sync::{Arc, atomic::{AtomicBool, AtomicU64, Ordering}, mpsc::{self, Receiver, RecvTimeoutError, Sender}}, thread, time::{Duration, Instant, SystemTime}};

pub const VERSION: &str = env!("TALKY_VERSION");
const LANGUAGES: [(&str, &str); 6] = [("Automatisch", ""), ("Deutsch", "de"), ("Englisch", "en"), ("Französisch", "fr"), ("Spanisch", "es"), ("Italienisch", "it")];
const PASTES: [(&str, &str); 3] = [("ctrl+v", "Mit Strg+V einfügen"), ("ctrl+shift+v", "Mit Strg+Umschalt+V einfügen (Terminal)"), ("none", "Nur in die Zwischenablage legen")];

pub enum Event {
    Menu(String),
    Heard(Result<String, String>),
    Loaded(bool),
    Fetched(Model, Result<(), String>),
    Note(String),
}

/// Work for the one thread that owns the native session.
enum Job {
    Load(PathBuf),
    Decode { sound: Sound, model: PathBuf, language: String, clean: bool, vocabulary: Vec<String> },
    Unload,
}

/// Work for the one thread that owns the clipboard.
enum Output {
    Copy(String),
    Paste { text: String, target: u64, key: Key, shift: bool, restore: bool },
}

struct Download {
    model: Model,
    done: Arc<AtomicU64>,
    stop: Arc<AtomicBool>,
}

struct App {
    config: Config,
    /// Why config.json cannot be read. Nothing is saved over a file the user has to repair.
    broken: Option<String>,
    saved: Option<SystemTime>,
    catalog: Vec<Model>,
    installed: Vec<String>,
    history: Vec<String>,
    last: Option<String>,
    message: String,
    limit: Option<&'static str>,

    trigger: Trigger,
    was: (bool, bool),
    recorder: Option<Recorder>,
    busy: bool,
    loaded: bool,
    ended: Instant,
    checked: Instant,
    target: u64,
    download: Option<Download>,

    events: Sender<Event>,
    jobs: Sender<Job>,
    output: Sender<Output>,
}

fn speak(jobs: Receiver<Job>, events: Sender<Event>) {
    let mut speech = Speech::new();
    for job in jobs {
        match job {
            // Warms the model while the user is still speaking.
            Job::Load(model) => drop(speech.load(&model).inspect_err(|error| config::log(&format!("Modell lädt nicht: {error}")))),
            Job::Decode { sound, model, language, clean, vocabulary } => {
                let _ = events.send(Event::Heard(speech.decode(&sound.speech(), &model, &language, clean, &vocabulary)));
            }
            Job::Unload => speech.unload(),
        }
        let _ = events.send(Event::Loaded(speech.loaded()));
    }
}

fn deliver(outputs: Receiver<Output>, events: Sender<Event>) {
    let mut board = None;
    for output in outputs {
        if board.is_none() {
            board = arboard::Clipboard::new().ok();
        }
        let Some(board) = board.as_mut() else {
            let _ = events.send(Event::Note("Zwischenablage nicht verfügbar".into()));
            continue;
        };
        match output {
            Output::Copy(text) => drop(board.set_text(text)),
            Output::Paste { text, target, key, shift, restore } => {
                let before = if restore { board.get_text().ok() } else { None };
                if board.set_text(text.as_str()).is_err() {
                    continue;
                }
                // Wait for held keys to clear. Never paste into another window.
                let ready = || platform::foreground() == target && !platform::down(key) && !Key::MODIFIERS.iter().any(|&key| platform::down(key));
                let pasted = (0..20).any(|_| {
                    thread::sleep(Duration::from_millis(40));
                    ready()
                });
                if !pasted {
                    let _ = events.send(Event::Note("Nicht eingefügt. Der Text liegt in der Zwischenablage.".into()));
                    continue;
                }
                platform::paste(shift);
                // Give the app time to read the clipboard, then hand back what was there.
                if let Some(before) = before {
                    thread::sleep(Duration::from_millis(600));
                    if board.get_text().is_ok_and(|now| now == text) {
                        let _ = board.set_text(before);
                    }
                }
            }
        }
    }
}

fn stamp() -> Option<SystemTime> {
    fs::metadata(config::file()).and_then(|file| file.modified()).ok()
}

impl App {
    fn new(events: Sender<Event>, jobs: Sender<Job>, output: Sender<Output>) -> App {
        let (config, broken) = match Config::load() {
            Ok(config) => (config, None),
            Err(error) => (Config::default(), Some(error)),
        };
        let history = fs::read_to_string(config::data().join("history.json")).ok().and_then(|text| serde_json::from_str(&text).ok()).unwrap_or_default();
        let mut app = App {
            config, broken, saved: None, catalog: catalog::catalog(), installed: Vec::new(), history, last: None, message: String::new(),
            limit: platform::limit(), trigger: Trigger::default(), was: (false, false), recorder: None, busy: false, loaded: false,
            ended: Instant::now(), checked: Instant::now(), target: 0, download: None, events, jobs, output,
        };
        // Leave a file with every setting in it, to edit by hand.
        if stamp().is_none() {
            let _ = app.config.save();
        }
        app.saved = stamp();
        app.refresh();
        app
    }

    /// The model to dictate with, if it is installed.
    fn model(&self) -> Option<&Model> {
        self.catalog.iter().find(|model| model.file == self.config.model && self.installed.contains(&model.file))
    }

    fn refresh(&mut self) {
        self.checked = Instant::now();
        self.installed = self.catalog.iter().filter(|model| model.installed()).map(|model| model.file.clone()).collect();
        if stamp() != self.saved {
            self.saved = stamp();
            match Config::load() {
                Ok(config) => (self.config, self.broken) = (config, None),
                Err(error) => self.broken = Some(error),
            }
        }
    }

    fn change(&mut self, edit: impl FnOnce(&mut Config)) {
        if self.broken.is_some() {
            return;
        }
        edit(&mut self.config);
        if let Err(error) = self.config.save() {
            self.message = format!("Einstellungen nicht gespeichert: {error}");
        }
        self.saved = stamp();
    }

    // MARK: Recording

    fn start(&mut self) {
        if self.busy || self.recorder.is_some() {
            return;
        }
        let Some(model) = self.model().map(Model::path) else {
            self.message = "Zuerst ein Modell laden: Menü „Modell“".into();
            return;
        };
        match Recorder::start() {
            Ok(recorder) => {
                self.recorder = Some(recorder);
                self.message.clear();
                let _ = self.jobs.send(Job::Load(model));
            }
            Err(error) => self.message = error,
        }
    }

    fn stop(&mut self) {
        let Some(recorder) = self.recorder.take() else { return };
        let duration = recorder.started.elapsed();
        self.trigger = Trigger::default();
        let sound = recorder.finish();
        let Some(model) = self.model().filter(|_| duration > Duration::from_millis(250)) else { return };
        let clean = self.config.clean && model.can_clean();
        let vocabulary = self.config.terms.iter().filter(|_| model.takes_vocabulary()).map(|term| term.word.clone()).collect();
        let _ = self.jobs.send(Job::Decode { sound, model: model.path(), language: self.config.language.clone(), clean, vocabulary });
        // Hands-free recordings may outlive a window switch, so paste where the user is now.
        (self.target, self.busy) = (platform::foreground(), true);
    }

    /// Discards the recording.
    fn cancel(&mut self) {
        if let Some(recorder) = self.recorder.take() {
            recorder.finish();
            self.trigger = Trigger::default();
        }
    }

    fn act(&mut self, action: Option<Action>) {
        match action {
            Some(Action::Start) => self.start(),
            Some(Action::Stop) => self.stop(),
            Some(Action::Cancel) => self.cancel(),
            Some(Action::Lock) | None => {}
        }
    }

    fn tick(&mut self) {
        let now = Instant::now();
        if self.limit.is_none() {
            let now_down = (platform::down(Key::named(&self.config.key).0), platform::down(Key::Escape));
            if now_down.1 && !self.was.1 {
                self.cancel();
            }
            if now_down.0 != self.was.0 {
                let action = self.trigger.press(now_down.0, now, self.recorder.is_some(), self.busy);
                self.act(action);
            }
            self.was = now_down;
        }
        let action = self.trigger.tick(now);
        self.act(action);
        if self.recorder.as_ref().is_some_and(|recorder| recorder.lost() || recorder.started.elapsed().as_secs() >= audio::LIMIT) {
            self.stop();
        }
        // Frees the model once it has not been used for a while.
        if self.loaded && self.recorder.is_none() && !self.busy && self.ended.elapsed().as_secs() >= self.config.timeout {
            self.loaded = false;
            let _ = self.jobs.send(Job::Unload);
        }
        if self.checked.elapsed() >= Duration::from_secs(2) {
            self.refresh();
        }
    }

    // MARK: Text

    /// Everything between the model's words and the text that gets pasted.
    fn polish(&self, heard: &str) -> String {
        let text = if self.config.format { format::lists(&format::corrections(heard)) } else { heard.into() };
        // Snippets come last and are inserted exactly as written.
        format::expand(&self.config.style.apply(&lexicon::correct(&text, &self.config.terms)), &self.config.snippets)
    }

    fn keep(&mut self, text: &str) {
        self.last = Some(text.into());
        if self.config.remember {
            self.history.insert(0, text.into());
            self.history.truncate(30);
            let _ = config::write(config::data().join("history.json"), &self.history);
        }
    }

    fn heard(&mut self, result: Result<String, String>) {
        (self.busy, self.ended) = (false, Instant::now());
        let text = match result.map(|heard| self.polish(&heard)) {
            Ok(text) if text.is_empty() => return,
            Ok(text) => text,
            Err(error) => return self.message = error,
        };
        self.keep(&text);
        let pastes = self.limit.is_none() && self.config.paste != "none";
        self.message = if pastes { String::new() } else { "Der Text liegt in der Zwischenablage.".into() };
        let _ = self.output.send(if pastes {
            Output::Paste { text, target: self.target, key: Key::named(&self.config.key).0, shift: self.config.paste == "ctrl+shift+v", restore: self.config.restore }
        } else {
            Output::Copy(text)
        });
    }

    fn copy(&mut self, text: Option<String>) {
        match text {
            Some(text) => {
                let _ = self.output.send(Output::Copy(text));
                self.message = "Kopiert".into();
            }
            None => self.message = "Verlauf leer".into(),
        }
    }

    // MARK: Models

    fn fetch(&mut self, model: Model) {
        if self.download.is_some() {
            return;
        }
        let (done, stop, events) = (Arc::new(AtomicU64::new(0)), Arc::new(AtomicBool::new(false)), self.events.clone());
        self.download = Some(Download { model: model.clone(), done: done.clone(), stop: stop.clone() });
        self.message.clear();
        thread::spawn(move || {
            let result = model.fetch(&stop, &done);
            let _ = events.send(Event::Fetched(model, result));
        });
    }

    // MARK: Menu

    /// Returns false when the app should end.
    fn handle(&mut self, event: Event) -> bool {
        let id = match event {
            Event::Menu(id) => id,
            Event::Heard(result) => return { self.heard(result); true },
            Event::Loaded(loaded) => return { self.loaded = loaded; true },
            Event::Note(note) => return { self.message = note; true },
            Event::Fetched(model, result) => {
                self.download = None;
                self.refresh();
                match result {
                    Ok(()) => {
                        self.message = format!("{} ist bereit", model.name);
                        if self.model().is_none() {
                            self.change(|config| config.model = model.file);
                        }
                    }
                    Err(error) => self.message = error,
                }
                return true;
            }
        };
        let (name, value) = id.split_once(':').unwrap_or((&id, ""));
        let value = value.to_string();
        match name {
            // Menu recordings are hands-free: they run until stopped.
            "toggle" if self.recorder.is_some() => self.stop(),
            "toggle" => {
                self.start();
                self.trigger.locked = self.recorder.is_some();
            }
            "copy" => self.copy(self.last.clone().or_else(|| self.history.first().cloned())),
            "entry" => self.copy(value.parse().ok().and_then(|index: usize| self.history.get(index).cloned())),
            "clear" => {
                (self.history, self.last) = (Vec::new(), None);
                let _ = fs::remove_file(config::data().join("history.json"));
            }
            "model" => match self.catalog.iter().find(|model| model.file == value).cloned() {
                Some(model) if self.installed.contains(&model.file) => self.change(|config| config.model = model.file),
                Some(model) => self.fetch(model),
                None => {}
            },
            "abort" => drop(self.download.as_ref().map(|download| download.stop.store(true, Ordering::Relaxed))),
            "language" => self.change(|config| config.language = value),
            "key" => self.change(|config| config.key = value),
            "paste" => self.change(|config| config.paste = value),
            "style" => self.change(|config| config.style = Style::ALL.iter().find(|style| style.1 == value).map_or(Style::Plain, |style| style.0)),
            "restore" => self.change(|config| config.restore = !config.restore),
            "remember" => self.change(|config| config.remember = !config.remember),
            "clean" => self.change(|config| config.clean = !config.clean),
            "format" => self.change(|config| config.format = !config.format),
            "settings" => platform::open(&config::file()),
            "models" => {
                let _ = fs::create_dir_all(catalog::folder());
                platform::open(&catalog::folder());
            }
            "quit" => {
                self.cancel();
                return false;
            }
            _ => {}
        }
        true
    }

    fn status(&self) -> String {
        let key = Key::named(&self.config.key).1;
        if let Some(error) = &self.broken {
            format!("config.json ist fehlerhaft und wird nicht überschrieben: {error}")
        } else if self.recorder.is_some() {
            if self.trigger.locked { "Nimmt auf. Zum Beenden die Taste drücken.".into() } else { "Nimmt auf …".into() }
        } else if self.busy {
            "Transkribiere …".into()
        } else if let Some(download) = &self.download {
            format!("Lade {} … {} %", download.model.name, download.done.load(Ordering::Relaxed) * 100 / download.model.size)
        } else if !self.message.is_empty() {
            self.message.clone()
        } else if self.model().is_none() {
            "Zuerst ein Modell laden: Menü „Modell“".into()
        } else if self.limit.is_some() {
            "Bereit. Aufnahme über dieses Menü.".into()
        } else {
            format!("Bereit. {key} halten und sprechen.")
        }
    }

    fn view(&self) -> View {
        let config = &self.config;
        let recording = self.recorder.is_some();
        let entries = self.history.iter().take(10).enumerate().map(|(index, text)| {
            let line: String = text.split_whitespace().collect::<Vec<_>>().join(" ");
            let short: String = line.chars().take(60).collect();
            Item::new(format!("entry:{index}"), if short.len() < line.len() { short + "…" } else { short })
        });
        let models = self.catalog.iter().map(|model| {
            if self.installed.contains(&model.file) {
                Item::check(format!("model:{}", model.file), &model.name, model.file == config.model)
            } else {
                Item::new(format!("model:{}", model.file), format!("{} laden ({} MB)", model.name, model.megabytes())).enabled(self.download.is_none())
            }
        });
        let other = (!LANGUAGES.iter().any(|language| language.1 == config.language)).then_some((config.language.as_str(), config.language.as_str()));
        let languages = LANGUAGES.into_iter().chain(other).map(|(name, code)| Item::check(format!("language:{code}"), name, code == config.language));
        let key = Key::named(&config.key).0;

        let mut menu = vec![Item::note(self.status())];
        menu.extend(self.limit.map(Item::note));
        menu.extend([
            Item::Separator,
            Item::new("toggle", if recording { "Aufnahme beenden" } else { "Aufnahme starten" }).enabled(!self.busy),
            Item::new("copy", "Letztes Diktat kopieren").enabled(self.last.is_some() || !self.history.is_empty()),
            Item::Menu("Verlauf".into(), entries.chain([
                Item::Separator, Item::check("remember", "Verlauf speichern", config.remember), Item::new("clear", "Verlauf löschen"),
            ]).collect()),
            Item::Separator,
            Item::Menu("Modell".into(), models.chain(self.download.as_ref().map(|_| Item::new("abort", "Download abbrechen"))).chain([
                Item::Separator, Item::new("models", "Modellordner öffnen"),
            ]).collect()),
            Item::Menu("Sprache".into(), languages.collect()),
        ]);
        if self.limit.is_none() {
            menu.push(Item::Menu("Taste".into(), Key::CHOICES.iter().map(|choice| Item::check(format!("key:{}", choice.1), choice.2, choice.0 == key)).collect()));
            menu.push(Item::Menu("Einfügen".into(), PASTES.iter().map(|paste| Item::check(format!("paste:{}", paste.0), paste.1, paste.0 == config.paste)).chain([
                Item::Separator, Item::check("restore", "Zwischenablage wiederherstellen", config.restore),
            ]).collect()));
        }
        menu.extend([
            Item::Menu("Stil".into(), Style::ALL.iter().map(|style| Item::check(format!("style:{}", style.1), style.2, style.0 == config.style)).collect()),
            Item::check("clean", "Füllwörter weglassen (Cohere Transcribe 2)", config.clean),
            Item::check("format", "Listen und Korrekturen erkennen", config.format),
            Item::new("settings", "Einstellungsdatei öffnen"),
            Item::Separator,
            Item::note(format!("Talky {VERSION}")),
            Item::new("quit", "Talky beenden"),
        ]);
        let state = if recording { State::Recording } else if self.busy { State::Busy } else { State::Idle };
        View { state, tip: if recording { "Talky nimmt auf".into() } else { "Talky".into() }, menu }
    }
}

/// Runs the tray app until the user quits.
pub fn run() {
    // Two copies would both paste.
    let _ = fs::create_dir_all(config::data());
    let lock = fs::File::create(config::data().join("talky.lock"));
    if lock.as_ref().is_ok_and(|lock| lock.try_lock().is_err()) {
        return config::log("Talky läuft bereits.");
    }
    let (events, inbox) = mpsc::channel();
    let (views, shown) = mpsc::channel();
    let (jobs, queue) = mpsc::channel();
    let (output, outputs) = mpsc::channel();
    let (heard, noted, sender) = (events.clone(), events.clone(), events.clone());
    thread::spawn(move || speak(queue, heard));
    thread::spawn(move || deliver(outputs, noted));
    thread::spawn(move || {
        let mut app = App::new(sender, jobs, output);
        let mut last = None;
        loop {
            match inbox.recv_timeout(Duration::from_millis(25)) {
                Ok(event) => {
                    // A clicked check item has toggled itself, so the menu is drawn again in any case.
                    if matches!(event, Event::Menu(_)) {
                        last = None;
                    }
                    if !app.handle(event) {
                        break;
                    }
                }
                Err(RecvTimeoutError::Disconnected) => break,
                Err(RecvTimeoutError::Timeout) => {}
            }
            app.tick();
            let view = app.view();
            if last.as_ref() != Some(&view) {
                last = Some(view.clone());
                if views.send(view).is_err() {
                    break;
                }
            }
        }
    });
    tray::run(shown, events);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn app() -> App {
        let (events, jobs, output) = (mpsc::channel().0, mpsc::channel().0, mpsc::channel().0);
        App {
            config: Config::default(), broken: None, saved: None, catalog: catalog::catalog(), installed: Vec::new(), history: Vec::new(), last: None,
            message: String::new(), limit: None, trigger: Trigger::default(), was: (false, false), recorder: None, busy: false, loaded: false,
            ended: Instant::now(), checked: Instant::now(), target: 0, download: None, events, jobs, output,
        }
    }

    fn labels(items: &[Item]) -> Vec<String> {
        items.iter().flat_map(|item| match item {
            Item::Action { label, .. } => vec![label.clone()],
            Item::Menu(label, items) => [vec![label.clone()], labels(items)].concat(),
            Item::Separator => Vec::new(),
        }).collect()
    }

    #[test]
    fn first_run_points_to_the_models() {
        let mut test = app();
        let view = test.view();
        assert_eq!(view.state, State::Idle);
        assert_eq!(labels(&view.menu)[0], "Zuerst ein Modell laden: Menü „Modell“");
        assert!(labels(&view.menu).contains(&"Cohere Transcribe 2 Nano laden (527 MB)".to_string()));
        // Without a model, nothing records.
        test.start();
        assert!(test.recorder.is_none() && !test.message.is_empty());
    }

    #[test]
    fn menu_follows_the_state() {
        let mut test = app();
        test.installed = vec![catalog::PRIMARY.into()];
        test.config.model = catalog::PRIMARY.into();
        assert_eq!(labels(&test.view().menu)[0], "Bereit. Rechte Strg-Taste halten und sprechen.");
        let models = test.view().menu.into_iter().find_map(|item| match item {
            Item::Menu(label, items) if label == "Modell" => Some(items),
            _ => None,
        });
        assert!(models.unwrap().contains(&Item::check(format!("model:{}", catalog::PRIMARY), "Cohere Transcribe 2", true)));
        test.busy = true;
        assert_eq!((test.view().state, labels(&test.view().menu)[0].as_str()), (State::Busy, "Transkribiere …"));
        test.busy = false;
        // A broken settings file is reported and never overwritten.
        test.broken = Some("Zeile 3".into());
        test.change(|config| config.language = "de".into());
        assert!(test.config.language.is_empty() && labels(&test.view().menu)[0].contains("Zeile 3"));
        // Where keys cannot be read, the menu says so and offers no key to choose.
        test.broken = None;
        test.limit = Some("Wayland");
        let limited = labels(&test.view().menu);
        assert!(limited[1] == "Wayland" && !limited.contains(&"Taste".to_string()) && limited.contains(&"Aufnahme starten".to_string()));
    }

    #[test]
    fn polishes_and_keeps() {
        let mut test = app();
        test.config.remember = false;
        test.config.format = true;
        test.config.style = Style::Formal;
        test.config.terms = vec![lexicon::Term { word: "Talky".into(), heard: vec!["Talkie".into()] }];
        test.config.snippets = vec![format::Snippet { trigger: "Adresse".into(), text: "Hauptstraße 1".into() }];
        assert_eq!(test.polish("ich nutze talkie in der Adresse am Dienstag, nein, Mittwoch"), "Ich nutze Talky in der Hauptstraße 1 am Mittwoch.");
        test.keep("eins");
        assert!(test.last.as_deref() == Some("eins") && test.history.is_empty());
        let view = test.view();
        assert!(view.menu.contains(&Item::new("copy", "Letztes Diktat kopieren")));
    }
}
