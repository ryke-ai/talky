// No console window behind the tray icon.
#![cfg_attr(windows, windows_subsystem = "windows")]

mod app;
mod audio;
mod catalog;
mod check;
mod config;
mod format;
mod keys;
mod lexicon;
mod platform;
mod speech;
mod tray;

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let arguments: Vec<&str> = arguments.iter().map(String::as_str).collect();
    let result = match arguments[..] {
        [] => return app::run(),
        ["--version"] => return println!("Talky {}", app::VERSION),
        ["--smoke-test"] => check::smoke(false),
        ["--smoke-test", "--desktop"] => check::smoke(true),
        ["--self-test", wav, model, ref expected @ ..] => check::transcribe(wav, model, &expected.iter().map(|word| word.to_string()).collect::<Vec<_>>()),
        _ => Err("usage: talky [--version | --smoke-test [--desktop] | --self-test <wav> <model file> [expected word ...]]".into()),
    };
    if let Err(error) = result {
        eprintln!("FAILED: {error}");
        std::process::exit(1);
    }
}
