use cpal::{ErrorKind, FromSample, SampleFormat, SizedSample, traits::{DeviceTrait, HostTrait, StreamTrait}};
use std::{f32::consts::PI, sync::{Arc, Mutex, atomic::{AtomicBool, Ordering}, mpsc}, thread, time::Instant};

/// What the speech models expect.
pub const RATE: u32 = 16_000;
/// The longest recording, in seconds.
pub const LIMIT: u64 = 300;

/// Mono sound at the rate of the device it came from.
pub struct Sound {
    pub samples: Vec<f32>,
    pub rate: u32,
}

impl Sound {
    /// The sound as 16 kHz mono, ready for the model.
    pub fn speech(&self) -> Vec<f32> {
        resample(&self.samples, self.rate, RATE)
    }
}

/// Captures the default microphone into memory. Nothing is written to disk.
pub struct Recorder {
    pub started: Instant,
    lost: Arc<AtomicBool>,
    stop: mpsc::Sender<()>,
    thread: thread::JoinHandle<Sound>,
}

impl Recorder {
    pub fn start() -> Result<Recorder, String> {
        let (stop, stopped) = mpsc::channel::<()>();
        let (ready, opened) = mpsc::channel();
        let lost = Arc::new(AtomicBool::new(false));
        let flag = lost.clone();
        // The stream stays on the thread that made it, as some hosts require.
        let thread = thread::spawn(move || {
            let buffer = Arc::new(Mutex::new(Vec::new()));
            let stream = open(buffer.clone(), flag);
            let rate = stream.as_ref().map_or(RATE, |stream| stream.1);
            let _ = ready.send(stream.as_ref().map(|_| ()).map_err(String::clone));
            if stream.is_ok() {
                let _ = stopped.recv();
            }
            drop(stream);
            Sound { samples: std::mem::take(&mut *buffer.lock().unwrap()), rate }
        });
        opened.recv().map_err(|_| "Mikrofon nicht verfügbar".to_string())??;
        Ok(Recorder { started: Instant::now(), lost, stop, thread })
    }

    /// True once the microphone disappeared mid-recording.
    pub fn lost(&self) -> bool {
        self.lost.load(Ordering::Relaxed)
    }

    /// Ends the capture and hands over everything recorded.
    pub fn finish(self) -> Sound {
        let _ = self.stop.send(());
        self.thread.join().unwrap_or(Sound { samples: Vec::new(), rate: RATE })
    }
}

/// Whether there is a microphone to record from, for the self-check.
pub fn microphone() -> Option<String> {
    let device = cpal::default_host().default_input_device()?;
    Some(device.description().map_or("?".into(), |description| description.to_string()))
}

fn open(buffer: Arc<Mutex<Vec<f32>>>, lost: Arc<AtomicBool>) -> Result<(cpal::Stream, u32), String> {
    let device = cpal::default_host().default_input_device().ok_or("Kein Mikrofon gefunden")?;
    let config = device.default_input_config().map_err(|error| format!("Mikrofon nicht verfügbar: {error}"))?;
    let rate = config.sample_rate();
    let stream = match config.sample_format() {
        SampleFormat::F32 => capture::<f32>(&device, config, buffer, lost),
        SampleFormat::I16 => capture::<i16>(&device, config, buffer, lost),
        SampleFormat::U16 => capture::<u16>(&device, config, buffer, lost),
        SampleFormat::I32 => capture::<i32>(&device, config, buffer, lost),
        format => Err(format!("Mikrofonformat {format} wird nicht unterstützt")),
    }?;
    stream.play().map_err(|error| format!("Mikrofon nicht verfügbar: {error}"))?;
    Ok((stream, rate))
}

fn capture<T: SizedSample>(device: &cpal::Device, config: cpal::SupportedStreamConfig, buffer: Arc<Mutex<Vec<f32>>>, lost: Arc<AtomicBool>) -> Result<cpal::Stream, String>
where f32: FromSample<T> {
    let channels = config.channels() as usize;
    let limit = (LIMIT + 1) as usize * config.sample_rate() as usize;
    let data = move |frames: &[T], _: &cpal::InputCallbackInfo| {
        let mut buffer = buffer.lock().unwrap();
        if buffer.len() < limit {
            buffer.extend(frames.chunks(channels).map(|frame| frame.iter().map(|&sample| f32::from_sample_(sample)).sum::<f32>() / channels as f32));
        }
    };
    let failed = move |error: cpal::Error| {
        if !matches!(error.kind(), ErrorKind::DeviceChanged | ErrorKind::Xrun | ErrorKind::RealtimeDenied) {
            lost.store(true, Ordering::Relaxed);
        }
    };
    device.build_input_stream(config.into(), data, failed, None).map_err(|error| format!("Mikrofon nicht verfügbar: {error}"))
}

/// Converts between sample rates with a windowed sinc filter, which also
/// removes what the lower rate cannot carry.
pub fn resample(input: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from == to || input.is_empty() {
        return input.to_vec();
    }
    let step = from as f64 / to as f64;
    let cutoff = (1.0 / step).min(1.0) as f32;
    let reach = 16.0 / cutoff;
    (0..(input.len() as f64 / step) as usize).map(|index| {
        let center = index as f64 * step;
        let first = (center - reach as f64).ceil().max(0.0) as usize;
        let last = ((center + reach as f64).floor() as usize).min(input.len() - 1);
        let (mut sum, mut weights) = (0.0, 0.0);
        for (at, sample) in input[first..=last].iter().enumerate() {
            let offset = ((first + at) as f64 - center) as f32;
            let x = PI * offset * cutoff;
            let sinc = if x.abs() < 1e-6 { 1.0 } else { x.sin() / x };
            let weight = sinc * (0.5 + 0.5 * (PI * offset / reach).cos());
            sum += sample * weight;
            weights += weight;
        }
        sum / weights
    }).collect()
}

/// Reads a PCM or float WAV file as mono, for the self-test.
pub fn wav(bytes: &[u8]) -> Result<Sound, String> {
    let number = |at: usize, size: usize| bytes.get(at..at + size).map(|raw| raw.iter().rev().fold(0u32, |value, &byte| value << 8 | byte as u32));
    if bytes.get(..4) != Some(b"RIFF") || bytes.get(8..12) != Some(b"WAVE") {
        return Err("Keine WAV-Datei".into());
    }
    let (mut at, mut format) = (12, None);
    while let (Some(id), Some(size)) = (bytes.get(at..at + 4), number(at + 4, 4)) {
        let body = at + 8;
        if id == b"fmt " {
            format = Some((number(body, 2), number(body + 2, 2), number(body + 4, 4), number(body + 14, 2)));
        } else if id == b"data" {
            let Some((Some(kind), Some(channels), Some(rate), Some(bits))) = format else { break };
            let data = &bytes[body..bytes.len().min(body.saturating_add(size as usize))];
            let samples: Vec<f32> = match (kind, bits) {
                (1, 16) => data.chunks_exact(2).map(|raw| i16::from_le_bytes([raw[0], raw[1]]) as f32 / 32768.0).collect(),
                (3, 32) => data.chunks_exact(4).map(|raw| f32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]])).collect(),
                _ => return Err("Nur 16-Bit-PCM oder 32-Bit-Float".into()),
            };
            let channels = channels.max(1) as usize;
            return Ok(Sound { samples: samples.chunks_exact(channels).map(|frame| frame.iter().sum::<f32>() / channels as f32).collect(), rate });
        }
        at = body + size as usize + (size as usize & 1);
    }
    Err("WAV-Datei ohne Audiodaten".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(hertz: f32, rate: u32) -> Vec<f32> {
        (0..rate).map(|index| (2.0 * PI * hertz * index as f32 / rate as f32).sin()).collect()
    }

    fn power(samples: &[f32]) -> f32 {
        let inner = &samples[samples.len() / 4..samples.len() * 3 / 4];
        inner.iter().map(|sample| sample * sample).sum::<f32>() / inner.len() as f32
    }

    #[test]
    fn resamples() {
        for rate in [44_100, 48_000, 8_000, 22_050] {
            let speech = resample(&tone(440.0, rate), rate, RATE);
            assert!((speech.len() as i64 - RATE as i64).abs() <= 1, "{rate}");
            // A tone keeps its strength and its pitch.
            assert!((power(&speech) - 0.5).abs() < 0.02, "{rate}");
            let crossings = speech.windows(2).filter(|pair| pair[0] < 0.0 && pair[1] >= 0.0).count();
            assert!((crossings as i64 - 440).abs() <= 2, "{rate}");
        }
        // What 16 kHz cannot carry is removed, not folded into the speech band.
        assert!(power(&resample(&tone(12_000.0, 48_000), 48_000, RATE)) < 0.001);
        assert_eq!(resample(&[0.5; 8], RATE, RATE), [0.5; 8]);
    }

    #[test]
    fn reads_wav() {
        let mut file = b"RIFF\0\0\0\0WAVEfmt \x10\0\0\0\x01\0\x02\0\x22\x56\0\0\0\0\0\0\x04\0\x10\0LIST\x03\0\0\0abc\0data\x08\0\0\0".to_vec();
        file.extend([0, 0x40, 0, 0x40, 0, 0xC0, 0, 0x40]);
        let sound = wav(&file).unwrap();
        assert_eq!((sound.rate, sound.samples), (22_050, vec![0.5, 0.0]));
        assert!(wav(b"RIFF").is_err());
    }
}
