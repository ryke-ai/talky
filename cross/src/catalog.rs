use crate::config;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::{fs, io::{Read, Write}, path::{Path, PathBuf}, sync::atomic::{AtomicBool, AtomicU64, Ordering}, time::Duration};

/// One entry of Resources/Models.json, which the Mac app shares.
#[derive(Deserialize, Clone, PartialEq, Debug)]
pub struct Model {
    pub name: String,
    pub file: String,
    pub digest: String,
    pub size: u64,
    pub url: String,
    /// Set on the Mac app's editing model, which cannot transcribe.
    #[serde(default)]
    pub edits: bool,
}

pub const PRIMARY: &str = "cohere-transcribe-2.0-Q8_0.gguf";

pub fn catalog() -> Vec<Model> {
    let all: Vec<Model> = serde_json::from_str(include_str!("../../Resources/Models.json")).expect("Models.json");
    all.into_iter().filter(|model| !model.edits).collect()
}

pub fn folder() -> PathBuf {
    config::data().join("models")
}

fn hex(hash: Sha256) -> String {
    hash.finalize().iter().map(|byte| format!("{byte:02x}")).collect()
}

impl Model {
    pub fn path(&self) -> PathBuf {
        folder().join(&self.file)
    }

    pub fn installed(&self) -> bool {
        fs::metadata(self.path()).is_ok_and(|file| file.len() == self.size)
    }

    /// Only Cohere Transcribe 2 can drop filler words.
    pub fn can_clean(&self) -> bool {
        self.file.starts_with("cohere-transcribe-2")
    }

    /// Whisper models answer a word list with nonsense in runtime 0.6.0, so they get none.
    pub fn takes_vocabulary(&self) -> bool {
        !self.file.starts_with("whisper")
    }

    pub fn megabytes(&self) -> u64 {
        self.size / 1_000_000
    }

    pub fn verify(&self, path: &Path) -> Result<(), String> {
        let mut file = fs::File::open(path).map_err(|error| error.to_string())?;
        self.copy(&mut file, None, &AtomicBool::new(false), &AtomicU64::new(0))
    }

    /// Downloads the model and keeps it only if size and SHA-256 match the catalog.
    pub fn fetch(&self, stop: &AtomicBool, progress: &AtomicU64) -> Result<(), String> {
        let part = folder().join(format!("{}.part", self.file));
        let result = self.download(&part, stop, progress).and_then(|()| fs::rename(&part, self.path()).map_err(|error| error.to_string()));
        if result.is_err() {
            let _ = fs::remove_file(&part);
        }
        result
    }

    fn download(&self, part: &Path, stop: &AtomicBool, progress: &AtomicU64) -> Result<(), String> {
        fs::create_dir_all(folder()).map_err(|error| error.to_string())?;
        let agent = ureq::Agent::new_with_config(ureq::Agent::config_builder().timeout_connect(Some(Duration::from_secs(30))).build());
        let response = agent.get(&self.url).call().map_err(|error| format!("Download nicht verfügbar: {error}"))?;
        let mut body = response.into_body().into_reader();
        let mut file = fs::File::create(part).map_err(|error| error.to_string())?;
        self.copy(&mut body, Some(&mut file), stop, progress)
    }

    /// Reads everything, optionally into a file, and compares size and SHA-256 with the catalog.
    fn copy(&self, from: &mut impl Read, mut to: Option<&mut fs::File>, stop: &AtomicBool, progress: &AtomicU64) -> Result<(), String> {
        let (mut hash, mut size, mut chunk) = (Sha256::new(), 0u64, vec![0u8; 1 << 16]);
        while size <= self.size {
            if stop.load(Ordering::Relaxed) {
                return Err("Download abgebrochen.".into());
            }
            let count = from.read(&mut chunk).map_err(|error| format!("Download unterbrochen: {error}"))?;
            if count == 0 {
                break;
            }
            hash.update(&chunk[..count]);
            if let Some(file) = to.as_mut() {
                file.write_all(&chunk[..count]).map_err(|error| error.to_string())?;
            }
            size += count as u64;
            progress.store(size, Ordering::Relaxed);
        }
        if size == self.size && hex(hash) == self.digest { Ok(()) } else { Err("Download unvollständig oder beschädigt.".into()) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // The catalog checks of the Mac app's --smoke-test.
    #[test]
    fn entries() {
        let catalog = catalog();
        assert!(catalog.iter().any(|model| model.file == PRIMARY));
        for model in &catalog {
            assert_eq!(catalog.iter().filter(|other| other.file == model.file).count(), 1);
            assert!(model.file.ends_with(".gguf") && model.url.ends_with(&format!("/{}", model.file)));
            assert!(model.url.starts_with("https://huggingface.co/"));
            assert!(model.size > 0 && model.digest.len() == 64 && model.digest.chars().all(|c| c.is_ascii_hexdigit()));
        }
    }
}
