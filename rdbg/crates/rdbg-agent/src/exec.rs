//! One-shot command execution.

use rdbg_proto::{AgentMsg, OUTPUT_CHUNK, Response, Stream};
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt};
use tokio::process::Command;
use tokio::sync::{mpsc, oneshot, watch};
use tokio::time::Instant;

/// After the command has ended, its output is read until the pipe is empty.
/// A background process it started can keep the pipe open and even keep
/// writing, so both the waiting time and the amount are limited. Time spent
/// sending over a slow link does not count.
const DRAIN_WAIT: Duration = Duration::from_secs(2);
const DRAIN_BYTES: usize = 128 * 1024;

/// Find a program in PATH.
fn find_in_path(name: &str) -> Option<std::path::PathBuf> {
    let path = std::env::var_os("PATH")?;
    std::env::split_paths(&path)
        .map(|dir| dir.join(name))
        .find(|p| p.is_file())
}

/// Shells present on this machine. The first one is the default.
pub fn available_shells() -> Vec<String> {
    let mut shells = Vec::new();
    if cfg!(windows) {
        shells.push("powershell".to_string());
        shells.push("cmd".to_string());
        if find_in_path("pwsh.exe").is_some() {
            shells.push("pwsh".to_string());
        }
    } else {
        for sh in ["bash", "sh"] {
            if find_in_path(sh).is_some() {
                shells.push(sh.to_string());
            }
        }
        if find_in_path("pwsh").is_some() {
            shells.push("pwsh".to_string());
        }
    }
    shells
}

/// Resolve an empty or requested shell name to one that exists.
pub fn pick_shell(requested: &str) -> Result<String, String> {
    let shells = available_shells();
    if requested.is_empty() {
        return shells.first().cloned().ok_or_else(|| "no shell found".to_string());
    }
    let requested = requested.to_ascii_lowercase();
    if shells.contains(&requested) {
        Ok(requested)
    } else {
        Err(format!(
            "shell '{requested}' is not available on this machine (available: {})",
            shells.join(", ")
        ))
    }
}

/// PowerShell's -EncodedCommand wants base64 of the UTF-16LE script. Passing
/// the script this way avoids every quoting problem.
fn powershell_encoded(command: &str) -> Result<String, String> {
    use base64::Engine;
    let script = format!(
        "$ProgressPreference='SilentlyContinue';\
         try{{[Console]::OutputEncoding=New-Object System.Text.UTF8Encoding $false}}catch{{}};\
         $OutputEncoding=[Console]::OutputEncoding;\n{command}"
    );
    let utf16: Vec<u8> = script.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    let encoded = base64::engine::general_purpose::STANDARD.encode(utf16);
    // The Windows command line is limited to 32767 characters.
    if encoded.len() > 30000 {
        return Err("command too long for one call; write it to a .ps1 file with file_write \
                    and run that file"
            .to_string());
    }
    Ok(encoded)
}

fn build(shell: &str, command: &str) -> Result<Command, String> {
    let mut cmd;
    match shell {
        "powershell" | "pwsh" => {
            cmd = Command::new(if shell == "pwsh" { "pwsh" } else { "powershell.exe" });
            cmd.args([
                "-NoLogo",
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-OutputFormat",
                "Text",
                "-EncodedCommand",
            ]);
            cmd.arg(powershell_encoded(command)?);
        }
        #[cfg(windows)]
        "cmd" => {
            cmd = Command::new("cmd.exe");
            // cmd has its own quoting rules, so the line is passed verbatim.
            // chcp 65001 makes the output UTF-8 instead of the OEM code page.
            cmd.raw_arg(format!("/d /s /c \"chcp 65001>nul & {command}\""));
        }
        "bash" | "sh" => {
            cmd = Command::new(shell);
            cmd.arg("-c").arg(command);
        }
        other => return Err(format!("unknown shell '{other}'")),
    }
    Ok(cmd)
}

/// Kills the process group if the task running the command is dropped (agent
/// shutting down). On Windows the job object does this job.
struct TreeGuard(Option<u32>);

impl Drop for TreeGuard {
    fn drop(&mut self) {
        #[cfg(unix)]
        if let Some(pid) = self.0 {
            crate::platform::kill_tree(pid);
        }
    }
}

async fn pump<R: AsyncRead + Unpin>(
    mut reader: R,
    stream: Stream,
    id: u64,
    tx: mpsc::Sender<AgentMsg>,
    mut ended: watch::Receiver<bool>,
) {
    let mut buf = vec![0u8; OUTPUT_CHUNK];
    let mut wait_left = DRAIN_WAIT;
    let mut bytes_left = DRAIN_BYTES;
    loop {
        let has_ended = *ended.borrow();
        let read = if has_ended {
            let start = Instant::now();
            let Ok(read) = tokio::time::timeout(wait_left, reader.read(&mut buf)).await else {
                break;
            };
            wait_left = wait_left.saturating_sub(start.elapsed());
            read
        } else {
            tokio::select! {
                read = reader.read(&mut buf) => read,
                changed = ended.changed() => match changed {
                    Ok(()) => continue,
                    Err(_) => break,
                },
            }
        };
        match read {
            Ok(0) | Err(_) => break,
            Ok(n) => {
                let msg = AgentMsg::ExecOutput {
                    id,
                    stream,
                    data: buf[..n].to_vec(),
                };
                if tx.send(msg).await.is_err() {
                    break;
                }
                if has_ended {
                    bytes_left = bytes_left.saturating_sub(n);
                    if bytes_left == 0 {
                        break;
                    }
                }
            }
        }
    }
}

/// Run `command` and stream its output to `tx`. The process and its children
/// are killed on timeout, when `kill` fires, or when `kill`'s sender is
/// dropped (connection lost).
#[allow(clippy::too_many_arguments)]
pub async fn run(
    id: u64,
    shell: &str,
    command: &str,
    cwd: Option<&str>,
    programs: Option<&Path>,
    timeout_ms: u64,
    tx: mpsc::Sender<AgentMsg>,
    mut kill: oneshot::Receiver<()>,
) -> Result<Response, String> {
    let shell = pick_shell(shell)?;
    let mut cmd = build(&shell, command)?;
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    if let Some(dir) = cwd {
        cmd.current_dir(crate::fs::expand(dir));
    }
    if let Some(programs) = programs {
        let path = std::env::var_os("PATH").unwrap_or_default();
        let all = std::iter::once(programs.to_path_buf()).chain(std::env::split_paths(&path));
        cmd.env("PATH", std::env::join_paths(all).map_err(|e| e.to_string())?);
    }
    #[cfg(unix)]
    cmd.process_group(0);
    #[cfg(windows)]
    cmd.creation_flags(crate::platform::CREATE_NO_WINDOW);

    let mut child = cmd.spawn().map_err(|e| format!("cannot start {shell}: {e}"))?;
    let pid = child.id();
    let mut guard = TreeGuard(pid);
    let (ended_tx, ended) = watch::channel(false);
    let (stdout, stderr) = (child.stdout.take().unwrap(), child.stderr.take().unwrap());
    let out = tokio::spawn(pump(stdout, Stream::Stdout, id, tx.clone(), ended.clone()));
    let err = tokio::spawn(pump(stderr, Stream::Stderr, id, tx, ended));

    enum End {
        Exited(std::io::Result<std::process::ExitStatus>),
        TimedOut,
        Killed,
    }
    let end = tokio::select! {
        status = child.wait() => End::Exited(status),
        _ = tokio::time::sleep(Duration::from_millis(timeout_ms)) => End::TimedOut,
        _ = &mut kill => End::Killed,
    };
    let timed_out = matches!(end, End::TimedOut);
    let killed = matches!(end, End::Killed);
    let status = match end {
        End::Exited(status) => status,
        End::TimedOut | End::Killed => {
            if let Some(pid) = pid {
                let _ = tokio::task::spawn_blocking(move || crate::platform::kill_tree(pid)).await;
            }
            let _ = child.start_kill();
            child.wait().await
        }
    };
    if killed {
        // Nobody reads the rest.
        out.abort();
        err.abort();
    } else {
        let _ = ended_tx.send(true);
    }
    let _ = out.await;
    let _ = err.await;
    guard.0 = None;
    let status = status.map_err(|e| format!("wait failed: {e}"))?;
    Ok(Response::ExecExit {
        code: status.code(),
        timed_out,
    })
}
