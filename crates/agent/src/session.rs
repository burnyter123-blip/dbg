use portable_pty::{ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};
use rdbg_proto::{AgentMsg, OUTPUT_CHUNK};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex, mpsc as std_mpsc};
use std::time::Duration;
use tokio::sync::mpsc;

struct Session {
    input: std_mpsc::Sender<Vec<u8>>,
    master: Box<dyn MasterPty + Send>,
    killer: Box<dyn ChildKiller + Send + Sync>,
    typed: Vec<u8>,
}

#[derive(Default)]
pub struct Sessions {
    map: Arc<Mutex<HashMap<u32, Session>>>,
    next: AtomicU32,
}

const CURSOR_QUERY: &[u8] = b"\x1b[6n";
const CURSOR_AT_START: &[u8] = b"\x1b[1;1R";

fn take_cursor_query(output: &mut Vec<u8>) -> bool {
    let found = output.windows(CURSOR_QUERY.len()).position(|bytes| bytes == CURSOR_QUERY);
    if let Some(at) = found {
        output.drain(at..at + CURSOR_QUERY.len());
    }
    found.is_some()
}

fn command_for(shell: &str, is_terminal: bool) -> CommandBuilder {
    let mut cmd;
    match shell {
        "powershell" | "pwsh" => {
            cmd = CommandBuilder::new(if shell == "pwsh" { "pwsh" } else { "powershell.exe" });
            cmd.args(["-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass"]);
            if !is_terminal {
                cmd.args(["-NoExit", "-Command", "Remove-Module PSReadLine -ErrorAction SilentlyContinue"]);
            }
        }
        "cmd" => cmd = CommandBuilder::new("cmd.exe"),
        "bash" if !is_terminal => {
            cmd = CommandBuilder::new("bash");
            cmd.args(["--noprofile", "--norc", "-i"]);
        }
        other => {
            cmd = CommandBuilder::new(other);
            cmd.arg("-i");
        }
    }
    if cfg!(unix) {
        cmd.env("TERM", if is_terminal { "xterm-256color" } else { "dumb" });
    }
    cmd
}

impl Sessions {
    pub fn open(
        &self,
        shell: &str,
        cwd: Option<&str>,
        cols: u16,
        rows: u16,
        is_terminal: bool,
        tx: mpsc::Sender<AgentMsg>,
    ) -> Result<u32, String> {
        let shell = crate::exec::pick_shell(shell)?;
        let err = |e: anyhow::Error| format!("cannot open terminal: {e}");
        let pair = native_pty_system()
            .openpty(PtySize {
                rows,
                cols,
                pixel_width: 0,
                pixel_height: 0,
            })
            .map_err(err)?;
        let mut cmd = command_for(&shell, is_terminal);
        match cwd {
            Some(dir) => cmd.cwd(crate::fs::expand(dir)),
            None => {
                if let Ok(dir) = std::env::current_dir() {
                    cmd.cwd(dir);
                }
            }
        }
        let mut child = pair
            .slave
            .spawn_command(cmd)
            .map_err(|e| format!("cannot start {shell}: {e}"))?;
        drop(pair.slave);
        let mut reader = pair.master.try_clone_reader().map_err(err)?;
        let mut writer = pair.master.take_writer().map_err(err)?;
        let killer = child.clone_killer();
        let (input, input_rx) = std_mpsc::channel::<Vec<u8>>();

        let mut cursor_answer = cfg!(windows).then(|| input.clone());

        let session = self.next.fetch_add(1, Ordering::Relaxed) + 1;
        self.map.lock().unwrap().insert(
            session,
            Session {
                input,
                master: pair.master,
                killer,
                typed: Vec::new(),
            },
        );

        let out_tx = tx.clone();
        std::thread::spawn(move || {
            let mut buf = [0u8; OUTPUT_CHUNK];
            loop {
                match reader.read(&mut buf) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        let mut data = buf[..n].to_vec();
                        if cursor_answer.is_some() && take_cursor_query(&mut data) {
                            let answer = cursor_answer.take().expect("checked above");
                            let _ = answer.send(CURSOR_AT_START.to_vec());
                        }
                        let msg = AgentMsg::SessionOutput { session, data };
                        if out_tx.blocking_send(msg).is_err() {
                            break;
                        }
                    }
                }
            }
        });
        std::thread::spawn(move || {
            for data in input_rx {
                if writer.write_all(&data).and_then(|_| writer.flush()).is_err() {
                    break;
                }
            }
        });
        let map = self.map.clone();
        std::thread::spawn(move || {
            let code = child.wait().ok().map(|s| s.exit_code() as i32);
            drop(map.lock().unwrap().remove(&session));
            std::thread::sleep(Duration::from_millis(200));
            let _ = tx.blocking_send(AgentMsg::SessionExit { session, code });
        });
        Ok(session)
    }

    pub fn write(&self, session: u32, data: Vec<u8>) -> Result<Vec<String>, String> {
        let mut map = self.map.lock().unwrap();
        let s = map.get_mut(&session).ok_or_else(|| no_session(session))?;
        let lines = rdbg_proto::typed::lines(&mut s.typed, &data);
        s.input.send(data).map_err(|_| no_session(session))?;
        Ok(lines)
    }

    pub fn resize(&self, session: u32, cols: u16, rows: u16) -> Result<(), String> {
        let map = self.map.lock().unwrap();
        let s = map.get(&session).ok_or_else(|| no_session(session))?;
        let size = PtySize { rows, cols, pixel_width: 0, pixel_height: 0 };
        s.master.resize(size).map_err(|e| format!("cannot resize the terminal: {e}"))
    }

    pub fn close(&self, session: u32) -> Result<(), String> {
        let mut s = self
            .map
            .lock()
            .unwrap()
            .remove(&session)
            .ok_or_else(|| no_session(session))?;
        let _ = s.killer.kill();
        Ok(())
    }

    pub fn close_all(&self) {
        for (_, mut s) in self.map.lock().unwrap().drain() {
            let _ = s.killer.kill();
        }
    }
}

fn no_session(session: u32) -> String {
    format!("session {session} does not exist or has ended")
}
