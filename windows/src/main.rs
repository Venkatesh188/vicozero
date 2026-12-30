//! SayFeather for Windows: hold Right Ctrl, speak, release. The text is pasted where your cursor is.
//! All speech recognition runs in-process with TinyASR. There are no network calls.
#![cfg_attr(windows, windows_subsystem = "windows")] // No console window.

mod engine;
#[cfg(windows)]
mod win;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if let [_, flag, path] = args.as_slice() {
        if flag == "--transcribe" {
            match engine::transcribe_wav(path) {
                Ok(text) => println!("{text}"),
                Err(e) => {
                    eprintln!("{e}");
                    std::process::exit(1);
                }
            }
            return;
        }
    }
    #[cfg(windows)]
    win::run();
    #[cfg(not(windows))]
    eprintln!("On this system, only this works: SayFeather --transcribe file.wav");
}
