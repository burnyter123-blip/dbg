use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::{env, fs};

const PROGRAMS: [&str; 9] = [
    "rdbg-amd64.exe", "rdbg-arm64.exe", "rdbg-x86.exe",
    "rdbg-linux-x86_64.com", "rdbg-linux-aarch64.com", "rdbg-linux-arm.com", "rdbg-linux-x86.com",
    "rdbg-wayland-x86_64.com", "rdbg-wayland-aarch64.com",
];

fn main() -> Result<()> {
    env::set_current_dir(Path::new(env!("CARGO_MANIFEST_DIR")).join("../.."))?;
    match env::args().nth(1).as_deref() {
        Some("firmware") => firmware(Path::new("target/firmware"), Path::new("dist/firmware")),
        Some("card") => card(Path::new("dist/sdcard")),
        Some("rescue") => rescue(Path::new("dist/rescue")),
        _ => bail!("usage: cargo run -p rdbg-dist firmware | rescue | card"),
    }
}

fn firmware(build: &Path, dist: &Path) -> Result<()> {
    empty(dist)?;
    let project = read_json(&build.join("project_description.json"))?;
    let flasher = read_json(&build.join("flasher_args.json"))?;
    let mut sources = BTreeMap::new();
    for (offset, name) in flasher["flash_files"].as_object().context("the build has no files")? {
        sources.insert(u32::from_str_radix(offset.trim_start_matches("0x"), 16)?, name.as_str().unwrap_or_default());
    }
    let mut parts = Vec::new();
    for (offset, source) in sources {
        let (file, size, sha256) = copy(&build.join(source), dist)?;
        parts.push(json!({ "file": file, "offset": offset, "size": size, "sha256": sha256 }));
    }

    let table = fs::read(dist.join("partition-table.bin"))?;
    let board = table.chunks(32).find(|entry| entry[12..].starts_with(b"board\0")).context("there is no partition for the board")?;
    let number = |at: usize| u32::from_le_bytes([board[at], board[at + 1], board[at + 2], board[at + 3]]);
    write_json(&dist.join("firmware.json"), &json!({
        "version": project["project_version"],
        "chip": project["target"],
        "parts": parts,
        "board": { "offset": number(4), "size": number(8) },
    }))?;

    let mut boards = Vec::new();
    for entry in fs::read_dir("firmware/boards")? {
        boards.push(read_json(&entry?.path())?);
    }
    boards.retain(|preset| preset["example"] != true);
    boards.sort_by_key(|preset| preset["order"].as_u64());
    let boards: Vec<_> = boards.iter().map(|preset| json!({ "tested": preset["tested"], "board": preset["board"] })).collect();
    write_json(&dist.join("boards.json"), &json!({ "boards": boards }))
}

fn rescue(dist: &Path) -> Result<()> {
    let parts = Path::new("target/rescue-parts");
    empty(parts)?;
    for system in ["amd64", "386"] {
        docker(&parts.join(system), &[
            "--platform", &format!("linux/{system}"), "--target", "parts",
            "--build-context", "agent=dist/agents", "--build-context", "fonts=app/assets/fonts",
        ])?;
    }
    empty(dist)?;
    docker(dist, &["--build-context", &format!("systems={}", parts.display())])
}

fn docker(output: &Path, options: &[&str]) -> Result<()> {
    let done = Command::new("docker").args(["build", "--pull", "--output"]).arg(output).args(options).arg("rescue").status()?;
    ensure!(done.success(), "docker build failed");
    Ok(())
}

fn card(dist: &Path) -> Result<()> {
    empty(dist)?;
    let mut sources = BTreeMap::from([
        ("drive/rdbg.cmd".to_string(), PathBuf::from("sdcard/files/rdbg.cmd")),
        ("drive/rdbg.sh".to_string(), "sdcard/files/rdbg.sh".into()),
        ("layouts/keyboards.pack".to_string(), "sdcard/files/layouts/keyboards.pack".into()),
        ("images/rescue.iso".to_string(), "dist/rescue/rescue.iso".into()),
    ]);
    for name in PROGRAMS {
        sources.insert(format!("drive/{name}"), Path::new("dist/agents").join(name));
    }
    for entry in fs::read_dir("dist/rescue")? {
        let name = entry?.file_name().into_string().unwrap_or_default();
        if name.ends_with(".pack") {
            sources.insert(format!("tools/{name}"), Path::new("dist/rescue").join(name));
        }
    }
    for name in ["rescue-drivers.pack", "rescue32-drivers.pack"] {
        ensure!(sources.contains_key(&format!("tools/{name}")), "dist/rescue/{name} is missing");
    }
    let mut files = Vec::new();
    for (path, source) in sources {
        let (file, size, sha256) = copy(&source, dist)?;
        files.push(json!({ "path": path, "file": file, "size": size, "sha256": sha256 }));
    }
    write_json(&dist.join("card.json"), &json!({ "files": files }))
}

fn empty(directory: &Path) -> Result<()> {
    if directory.exists() {
        fs::remove_dir_all(directory)?;
    }
    Ok(fs::create_dir_all(directory)?)
}

fn copy(source: &Path, dist: &Path) -> Result<(String, usize, String)> {
    let content = fs::read(source).with_context(|| format!("{} is missing", source.display()))?;
    let name = source.file_name().context("not a file")?.to_string_lossy().into_owned();
    let target = dist.join(&name);
    ensure!(!target.exists(), "two files are called {name}");
    fs::write(target, &content)?;
    let sha256 = Sha256::digest(&content).iter().map(|byte| format!("{byte:02x}")).collect();
    Ok((name, content.len(), sha256))
}

fn read_json(path: &Path) -> Result<Value> {
    let content = fs::read(path).with_context(|| format!("{} is missing", path.display()))?;
    serde_json::from_slice(&content).with_context(|| format!("{} is damaged", path.display()))
}

fn write_json(path: &Path, value: &Value) -> Result<()> {
    Ok(fs::write(path, serde_json::to_string_pretty(value)? + "\n")?)
}
