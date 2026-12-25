mod agent_log;
mod choices;
mod interface;
mod jobs;
mod loading;
mod modules;
mod pages;
mod platform;
mod splash;
mod stills;

use std::process::ExitCode;

slint::include_modules!();

fn main() -> ExitCode {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        [] => interface::run(),
        ["splash"] => splash::run(),
        ["stills", directory] => match stills::write(std::path::Path::new(directory)) {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                eprintln!("{directory}: {error}");
                ExitCode::FAILURE
            }
        },
        _ => {
            eprintln!("usage: rescue-ui [splash | stills DIRECTORY]");
            ExitCode::from(2)
        }
    }
}
