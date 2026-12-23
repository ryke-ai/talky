use crate::{format::{Snippet, Style}, lexicon::Term};
use serde::{Deserialize, Serialize};
use std::{env, fs, path::PathBuf};

/// Everything the user can set. The tray menu writes this file and Talky
/// reads it again whenever it changes, so it can also be edited by hand.
#[derive(Serialize, Deserialize, Clone, PartialEq, Debug)]
#[serde(default)]
pub struct Config {
    /// File name of the active model, from the catalog.
    pub model: String,
    /// Language code such as "de", or empty to detect it.
    pub language: String,
    /// The key to hold: rctrl, rshift, ralt, pause or f9.
    pub key: String,
    /// How the text is inserted: ctrl+v, ctrl+shift+v or none.
    pub paste: String,
    pub clean: bool,
    pub restore: bool,
    pub remember: bool,
    pub format: bool,
    pub style: Style,
    /// Seconds after which an unused model is unloaded.
    pub timeout: u64,
    pub terms: Vec<Term>,
    pub snippets: Vec<Snippet>,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            model: String::new(), language: String::new(), key: "rctrl".into(), paste: "ctrl+v".into(),
            clean: true, restore: true, remember: true, format: false, style: Style::Plain, timeout: 300,
            terms: Vec::new(), snippets: Vec::new(),
        }
    }
}

fn home(variable: &str, fallback: &str) -> PathBuf {
    env::var_os(variable).filter(|value| !value.is_empty()).map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap_or_default()).join(fallback))
}

/// Where config.json lives.
pub fn folder() -> PathBuf {
    if cfg!(windows) { home("APPDATA", "AppData/Roaming").join("Talky") } else { home("XDG_CONFIG_HOME", ".config").join("talky") }
}

/// Where models, the history and the log live.
pub fn data() -> PathBuf {
    if cfg!(windows) { home("LOCALAPPDATA", "AppData/Local").join("Talky") } else { home("XDG_DATA_HOME", ".local/share").join("talky") }
}

pub fn file() -> PathBuf {
    folder().join("config.json")
}

/// Writes through a temporary file so a crash never leaves half a file.
pub fn write(path: PathBuf, value: &impl Serialize) -> Result<(), String> {
    let text = serde_json::to_string_pretty(value).map_err(|error| error.to_string())?;
    let part = path.with_extension("part");
    fs::create_dir_all(path.parent().unwrap()).and_then(|()| fs::write(&part, text + "\n")).and_then(|()| fs::rename(&part, &path)).map_err(|error| error.to_string())
}

impl Config {
    /// The saved settings, the defaults if there are none yet, or why the file cannot be read.
    pub fn load() -> Result<Config, String> {
        match fs::read_to_string(file()) {
            Ok(text) => serde_json::from_str(&text).map_err(|error| error.to_string()),
            Err(_) => Ok(Config::default()),
        }
    }

    pub fn save(&self) -> Result<(), String> {
        write(file(), self)
    }
}

/// Appends a line to the log. Transcripts never go here.
pub fn log(line: &str) {
    use std::io::Write;
    eprintln!("{line}");
    let _ = fs::create_dir_all(data());
    if let Ok(mut file) = fs::OpenOptions::new().create(true).append(true).open(data().join("talky.log")) {
        let _ = writeln!(file, "{line}");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults() {
        let partial: Config = serde_json::from_str(r#"{"language": "de", "style": "formal", "terms": [{"word": "Talky"}], "unknown": 1}"#).unwrap();
        assert!(partial.language == "de" && partial.style == Style::Formal && partial.key == "rctrl" && partial.timeout == 300);
        assert!(partial.terms[0].heard.is_empty() && partial.clean && partial.restore);
        let text = serde_json::to_string(&Config::default()).unwrap();
        assert_eq!(serde_json::from_str::<Config>(&text).unwrap(), Config::default());
    }
}
