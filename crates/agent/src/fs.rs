//! File operations. All functions block; call them from `spawn_blocking`.

use rdbg_proto::{DirEntry, FILE_CHUNK, FileStat, Request, Response};
use sha2::{Digest, Sha256};
use std::fs::{self, Metadata, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::PathBuf;
use std::time::UNIX_EPOCH;

/// Expand a leading `~` to the user's home directory.
pub fn expand(path: &str) -> PathBuf {
    let home = || std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"));
    if path == "~" {
        if let Some(h) = home() {
            return PathBuf::from(h);
        }
    } else if let Some(rest) = path.strip_prefix("~/").or_else(|| path.strip_prefix("~\\"))
        && let Some(h) = home() {
            return PathBuf::from(h).join(rest);
        }
    PathBuf::from(path)
}

fn stat_of(meta: &Metadata, is_symlink: bool) -> FileStat {
    FileStat {
        is_dir: meta.is_dir(),
        is_symlink,
        size: meta.len(),
        modified: meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs()),
        readonly: meta.permissions().readonly(),
    }
}

fn stat(path: &PathBuf) -> std::io::Result<FileStat> {
    let link = fs::symlink_metadata(path)?;
    let is_symlink = link.file_type().is_symlink();
    // Follow the link for size and type; a dangling link reports itself.
    let meta = fs::metadata(path).unwrap_or(link);
    Ok(stat_of(&meta, is_symlink))
}

/// Handle one `Fs*` request.
pub fn handle(req: Request) -> Result<Response, String> {
    let with_path = |path: &str, e: std::io::Error| format!("{path}: {e}");
    match req {
        Request::FsRead { path, offset, len } => {
            let mut f = fs::File::open(expand(&path)).map_err(|e| with_path(&path, e))?;
            let size = f.metadata().map_err(|e| with_path(&path, e))?.len();
            f.seek(SeekFrom::Start(offset)).map_err(|e| with_path(&path, e))?;
            let len = (len as usize).min(64 * FILE_CHUNK);
            let mut data = Vec::with_capacity(len);
            f.take(len as u64)
                .read_to_end(&mut data)
                .map_err(|e| with_path(&path, e))?;
            let eof = data.len() < len || offset + data.len() as u64 >= size;
            Ok(Response::Data { data, eof })
        }
        Request::FsWrite {
            path,
            offset,
            data,
            truncate,
            append,
        } => {
            let target = expand(&path);
            if truncate
                && let Some(parent) = target.parent() {
                    let _ = fs::create_dir_all(parent);
                }
            let mut opts = OpenOptions::new();
            opts.create(true);
            if append {
                opts.append(true);
            } else {
                opts.write(true).truncate(truncate);
            }
            let mut f = opts.open(&target).map_err(|e| with_path(&path, e))?;
            if !append {
                f.seek(SeekFrom::Start(offset)).map_err(|e| with_path(&path, e))?;
            }
            f.write_all(&data).map_err(|e| with_path(&path, e))?;
            Ok(Response::Ok)
        }
        Request::FsList { path } => {
            let dir = expand(&path);
            let mut entries = Vec::new();
            for entry in fs::read_dir(&dir).map_err(|e| with_path(&path, e))? {
                let entry = entry.map_err(|e| with_path(&path, e))?;
                entries.push(DirEntry {
                    name: entry.file_name().to_string_lossy().into_owned(),
                    stat: stat(&entry.path()).ok(),
                });
            }
            entries.sort_by_key(|a| a.name.to_lowercase());
            Ok(Response::List(entries))
        }
        Request::FsStat { path } => stat(&expand(&path))
            .map(Response::Stat)
            .map_err(|e| with_path(&path, e)),
        Request::FsRemove { path, recursive } => {
            let target = expand(&path);
            let meta = fs::symlink_metadata(&target).map_err(|e| with_path(&path, e))?;
            let result = if !meta.is_dir() {
                fs::remove_file(&target)
            } else if recursive {
                fs::remove_dir_all(&target)
            } else {
                fs::remove_dir(&target)
            };
            result.map(|_| Response::Ok).map_err(|e| with_path(&path, e))
        }
        Request::FsMkdir { path } => fs::create_dir_all(expand(&path))
            .map(|_| Response::Ok)
            .map_err(|e| with_path(&path, e)),
        Request::FsRename { from, to } => fs::rename(expand(&from), expand(&to))
            .map(|_| Response::Ok)
            .map_err(|e| format!("{from} -> {to}: {e}")),
        Request::FsHash { path } => {
            let mut f = fs::File::open(expand(&path)).map_err(|e| with_path(&path, e))?;
            let mut hasher = Sha256::new();
            let mut buf = vec![0u8; 64 * 1024];
            loop {
                let n = f.read(&mut buf).map_err(|e| with_path(&path, e))?;
                if n == 0 {
                    break;
                }
                hasher.update(&buf[..n]);
            }
            Ok(Response::Hash(hasher.finalize().to_vec()))
        }
        _ => Err("not a file request".to_string()),
    }
}
