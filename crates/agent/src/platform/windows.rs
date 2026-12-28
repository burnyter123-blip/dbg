use std::os::windows::process::CommandExt;
use std::process::{Command, Stdio};
use std::sync::OnceLock;
use windows::Win32::Foundation::HANDLE;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::Security::{GetTokenInformation, TOKEN_ELEVATION, TOKEN_QUERY, TokenElevation};
use windows::Win32::System::JobObjects::*;
use windows::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
use windows::core::{HSTRING, Owned, Result, w};

pub(crate) const CREATE_NO_WINDOW: u32 = 0x0800_0000;

static JOB: OnceLock<usize> = OnceLock::new();

pub(crate) fn kill_tree(pid: u32) {
    let _ = Command::new("taskkill")
        .args(["/T", "/F", "/PID", &pid.to_string()])
        .creation_flags(CREATE_NO_WINDOW)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

pub fn is_elevated() -> bool {
    let mut elevation = TOKEN_ELEVATION::default();
    let mut read = || unsafe {
        let mut token = HANDLE::default();
        OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token)?;
        let token = Owned::new(token);
        let size = size_of::<TOKEN_ELEVATION>() as u32;
        GetTokenInformation(*token, TokenElevation, Some((&raw mut elevation).cast()), size, &mut 0)
    };
    read().is_ok() && elevation.TokenIsElevated != 0
}

fn limit_job(flags: JOB_OBJECT_LIMIT) {
    let Some(job) = JOB.get() else { return };
    let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
    info.BasicLimitInformation.LimitFlags = flags;
    let size = size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32;
    let _ = unsafe {
        SetInformationJobObject(
            HANDLE(*job as _),
            JobObjectExtendedLimitInformation,
            (&raw const info).cast(),
            size,
        )
    };
}

fn top_down(width: i32, height: i32) -> BITMAPINFO {
    let header = BITMAPINFOHEADER {
        biSize: size_of::<BITMAPINFOHEADER>() as u32,
        biWidth: width,
        biHeight: -height,
        biPlanes: 1,
        biBitCount: 32,
        ..Default::default()
    };
    BITMAPINFO { bmiHeader: header, ..Default::default() }
}

pub struct Bitmap {
    pub context: HDC,
    pub width: i32,
    pub height: i32,
    pub bytes: *mut u8,
    bitmap: HBITMAP,
    previous: HGDIOBJ,
}

impl Bitmap {
    pub fn new(like: Option<HDC>, width: i32, height: i32) -> Result<Bitmap> {
        let mut bytes = std::ptr::null_mut();
        unsafe {
            let bitmap = CreateDIBSection(like, &top_down(width, height), DIB_RGB_COLORS, &mut bytes, None, 0)?;
            let context = CreateCompatibleDC(like);
            let previous = SelectObject(context, bitmap.into());
            Ok(Bitmap { context, width, height, bytes: bytes.cast(), bitmap, previous })
        }
    }
}

impl Drop for Bitmap {
    fn drop(&mut self) {
        unsafe {
            SelectObject(self.context, self.previous);
            let _ = DeleteDC(self.context);
            let _ = DeleteObject(self.bitmap.into());
        }
    }
}

pub fn kill_children_on_exit() {
    unsafe {
        let Ok(job) = CreateJobObjectW(None, None) else { return };
        let _ = JOB.set(job.0 as usize);
        limit_job(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE);
        let _ = AssignProcessToJobObject(job, GetCurrentProcess());
    }
}

pub fn relaunch_elevated(args: &str) -> bool {
    let Ok(exe) = std::env::current_exe() else { return false };
    limit_job(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK);
    let (exe, args) = (HSTRING::from(exe.as_os_str()), HSTRING::from(args));
    let result = unsafe { ShellExecuteW(None, w!("runas"), &exe, &args, None, SW_SHOWNORMAL) };
    let started = result.0 as usize > 32;
    if !started {
        limit_job(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE);
    }
    started
}
