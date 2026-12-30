//! Speech to text. No Windows code here, so it can be tested on any system.
use std::path::PathBuf;
use std::time::Instant;
use tinyasr::{Event, Models, Options, Session, Word};

/// The models folder next to the program.
fn model_dir() -> PathBuf {
    std::env::current_exe().ok().and_then(|p| Some(p.parent()?.join("models"))).unwrap_or_else(|| "models".into())
}

pub fn load() -> Result<Models, String> {
    let dir = model_dir();
    let mut m = Models::load_file(dir.join("en-ru-uk.tzf"), dir.join("silero_vad.onnx"))
        .map_err(|e| format!("The speech model in {} failed to load: {e}", dir.display()))?;
    // Paragraph breaks are a nicety: if this file is bad, dictation still works.
    let _ = m.set_para_file(Some(&dir.join("tinypar.tpar")));
    let cores = std::thread::available_parallelism().map_or(1, |n| n.get());
    m.set_threads((cores / 2).clamp(1, 4)); // Half: most PCs count two threads per core.
    Ok(m)
}

/// One recording.
pub struct Dictation<'m> {
    session: Session<'m>,
    done: Vec<Word>,
    pending: Vec<Word>,
}

impl<'m> Dictation<'m> {
    pub fn new(m: &'m Models) -> Result<Self, String> {
        let t0 = Instant::now();
        let opt = Options { clock: Some(Box::new(move || t0.elapsed().as_secs_f64())), ..Options::default() };
        Ok(Dictation { session: Session::new(m, "en", opt)?, done: vec![], pending: vec![] })
    }

    /// Feeds 16 kHz mono audio and returns the text so far.
    pub fn feed(&mut self, pcm: &[i16]) -> String {
        let pcm: Vec<f32> = pcm.iter().map(|&s| s as f32 / 32768.0).collect();
        let events = self.session.push(&pcm);
        self.apply(events)
    }

    pub fn finish(mut self) -> String {
        self.pending.clear();
        let events = self.session.finish();
        let text = self.apply(events);
        // TinyASR adds "..." when it thinks you stopped mid-thought. Releasing the key means you're done.
        text.strip_suffix("...").unwrap_or(&text).to_string()
    }

    fn apply(&mut self, events: Vec<Event>) -> String {
        for e in events {
            match e {
                Event::Commit(w) => self.done.extend(w),
                Event::Replace(w) => self.done = w,
                Event::Partial { open, tail } => self.pending = [open, tail].concat(),
                Event::Eou { .. } => {}
            }
        }
        join(self.done.iter().chain(&self.pending))
    }
}

fn join<'a>(words: impl Iterator<Item = &'a Word>) -> String {
    let mut text = String::new();
    for w in words {
        if !text.is_empty() && !w.join && !text.ends_with('\n') {
            text.push(' ');
        }
        text.push_str(&w.text);
    }
    text.trim().to_string()
}

/// Runs a 16 kHz mono 16-bit WAV through the same path as the microphone.
pub fn transcribe_wav(path: &str) -> Result<String, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("{path}: {e}"))?;
    let pcm = wav_samples(&bytes).ok_or("Needs a 16 kHz, mono, 16-bit WAV file")?;
    let models = load()?;
    let mut d = Dictation::new(&models)?;
    for chunk in pcm.chunks(1600) {
        d.feed(chunk);
    }
    Ok(d.finish())
}

fn wav_samples(b: &[u8]) -> Option<Vec<i16>> {
    if b.get(..4)? != b"RIFF" || b.get(8..12)? != b"WAVE" {
        return None;
    }
    let (mut at, mut format_ok) = (12, false);
    loop {
        let size = u32::from_le_bytes(b.get(at + 4..at + 8)?.try_into().ok()?) as usize;
        let body = b.get(at + 8..)?;
        match b.get(at..at + 4)? {
            b"fmt " => {
                let u16_at = |i: usize| Some(u16::from_le_bytes(body.get(i..i + 2)?.try_into().ok()?));
                let rate = u32::from_le_bytes(body.get(4..8)?.try_into().ok()?);
                format_ok = u16_at(2)? == 1 && rate == 16_000 && u16_at(14)? == 16;
            }
            b"data" if format_ok => {
                let data = &body[..size.min(body.len())];
                return Some(data.chunks_exact(2).map(|c| i16::from_le_bytes([c[0], c[1]])).collect());
            }
            _ => {}
        }
        at = at.checked_add(8 + size + size % 2)?;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn joins_words() {
        let w = |t: &str, join| Word { text: t.into(), start: 0.0, end: 0.0, join };
        let words = [w("Hello,", false), w("world.", false), w("\n\n", true), w("Next", false), w("one", false)];
        assert_eq!(join(words.iter()), "Hello, world.\n\nNext one");
    }

    #[test]
    fn rejects_bad_wavs() {
        assert!(wav_samples(b"").is_none());
        assert!(wav_samples(b"RIFF\0\0\0\0WAVEdata\xff\xff\xff\xff").is_none());
        assert!(wav_samples(b"RIFF\0\0\0\0WAVEjunk\xff\xff\xff\xff").is_none());
    }
}
