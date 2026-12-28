use rdbg_proto::{DirEntry, FILE_CHUNK, FileStat, Request, Response};
use sha2::{Digest, Sha256};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

pub fn expand(path: &str) -> PathBuf {
    let below = path.strip_prefix('~').filter(|rest| rest.is_empty() || rest.starts_with(['/', '\\']));
    match (below, std::env::home_dir()) {
        (Some(""), Some(home)) => home,
        (Some(rest), Some(home)) => home.join(&rest[1..]),
        _ => PathBuf::from(path),
    }
}

fn stat(path: &Path) -> io::Result<FileStat> {
    let link = fs::symlink_metadata(path)?;
    let is_symlink = link.is_symlink();
    let meta = fs::metadata(path).unwrap_or(link);
    let modified = meta.modified().ok().and_then(|time| time.duration_since(UNIX_EPOCH).ok());
    Ok(FileStat {
        is_dir: meta.is_dir(),
        is_symlink,
        size: meta.len(),
        modified: modified.map(|since| since.as_secs()),
        readonly: meta.permissions().readonly(),
    })
}

pub fn handle(request: Request) -> Result<Response, String> {
    let about = match &request {
        Request::FsRead { path, .. }
        | Request::FsWrite { path, .. }
        | Request::FsList { path }
        | Request::FsStat { path }
        | Request::FsRemove { path, .. }
        | Request::FsMkdir { path }
        | Request::FsHash { path } => path.clone(),
        Request::FsRename { from, to } => format!("{from} -> {to}"),
        _ => return Err("not a file request".to_string()),
    };
    answer(request).map_err(|e| format!("{about}: {e}"))
}

fn answer(request: Request) -> io::Result<Response> {
    match request {
        Request::FsRead { path, offset, len } => {
            let mut file = File::open(expand(&path))?;
            let size = file.metadata()?.len();
            file.seek(SeekFrom::Start(offset))?;
            let len = (len as usize).min(64 * FILE_CHUNK);
            let mut data = Vec::with_capacity(len);
            file.take(len as u64).read_to_end(&mut data)?;
            let eof = data.len() < len || offset + data.len() as u64 >= size;
            Ok(Response::Data { data, eof })
        }
        Request::FsWrite { path, offset, data } => {
            let target = expand(&path);
            if offset == Some(0)
                && let Some(parent) = target.parent()
            {
                let _ = fs::create_dir_all(parent);
            }
            let mut options = OpenOptions::new();
            match offset {
                Some(offset) => options.write(true).truncate(offset == 0),
                None => options.append(true),
            };
            let mut file = options.create(true).open(target)?;
            if let Some(offset) = offset {
                file.seek(SeekFrom::Start(offset))?;
            }
            file.write_all(&data)?;
            Ok(Response::Ok)
        }
        Request::FsList { path } => {
            let mut entries = Vec::new();
            for entry in fs::read_dir(expand(&path))? {
                let entry = entry?;
                entries.push(DirEntry {
                    name: entry.file_name().to_string_lossy().into_owned(),
                    stat: stat(&entry.path()).ok(),
                });
            }
            entries.sort_by_key(|a| a.name.to_lowercase());
            Ok(Response::List(entries))
        }
        Request::FsStat { path } => stat(&expand(&path)).map(Response::Stat),
        Request::FsRemove { path, recursive } => {
            let target = expand(&path);
            if !fs::symlink_metadata(&target)?.is_dir() {
                fs::remove_file(target)?;
            } else if recursive {
                fs::remove_dir_all(target)?;
            } else {
                fs::remove_dir(target)?;
            }
            Ok(Response::Ok)
        }
        Request::FsMkdir { path } => fs::create_dir_all(expand(&path)).map(|()| Response::Ok),
        Request::FsRename { from, to } => fs::rename(expand(&from), expand(&to)).map(|()| Response::Ok),
        Request::FsHash { path } => {
            let mut file = File::open(expand(&path))?;
            let mut hasher = Sha256::new();
            let mut buffer = vec![0u8; 64 * 1024];
            loop {
                let count = file.read(&mut buffer)?;
                if count == 0 {
                    return Ok(Response::Hash(hasher.finalize().to_vec()));
                }
                hasher.update(&buffer[..count]);
            }
        }
        _ => unreachable!("handle refuses other requests"),
    }
}
