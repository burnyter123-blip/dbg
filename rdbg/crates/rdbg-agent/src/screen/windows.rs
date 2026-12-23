//! Screens through GDI, which works on every Windows and in virtual machines.

use super::{Capture, Grab, HIDDEN};
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use rdbg_screen::Pixels;
use std::ffi::c_void;
use std::ptr::{null, null_mut};
use windows_sys::Win32::Foundation::{LPARAM, POINT, RECT};
use windows_sys::Win32::Graphics::Gdi::{
    BI_RGB, BITMAPINFO, BITMAPINFOHEADER, BitBlt, CAPTUREBLT, CreateCompatibleDC, CreateDIBSection,
    DIB_RGB_COLORS, DeleteDC, DeleteObject, EnumDisplayMonitors, GdiFlush, GetDC, GetMonitorInfoW,
    HBITMAP, HDC, HGDIOBJ, HMONITOR, MONITORINFOEXW, ReleaseDC, SRCCOPY, SelectObject,
};
use windows_sys::Win32::System::StationsAndDesktops::{
    CloseDesktop, DESKTOP_READOBJECTS, OpenInputDesktop,
};
use windows_sys::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE, SetThreadDpiAwarenessContext,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GetCursorPos, MONITORINFOF_PRIMARY, SetCursorPos,
};

/// Without this, Windows gives enlarged desktops in made-up pixels.
pub fn use_real_pixels() {
    unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE) };
}

/// Windows shows UAC prompts and the lock screen on a desktop of their own,
/// which programs of the user may not open.
fn is_hidden() -> bool {
    let desktop = unsafe { OpenInputDesktop(0, 0, DESKTOP_READOBJECTS) };
    if desktop.is_null() {
        return true;
    }
    unsafe { CloseDesktop(desktop) };
    false
}

pub struct Desktop {
    canvas: Option<Canvas>,
}

impl Desktop {
    pub fn open() -> Desktop {
        Desktop { canvas: None }
    }
}

/// Memory that GDI can draw into.
struct Canvas {
    context: HDC,
    bitmap: HBITMAP,
    previous: HGDIOBJ,
    bytes: *mut u8,
    width: u32,
    height: u32,
}

impl Canvas {
    fn new(width: u32, height: u32) -> Result<Canvas, String> {
        let mut info: BITMAPINFO = unsafe { std::mem::zeroed() };
        info.bmiHeader = BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: width as i32,
            // Negative: the first row is the top one.
            biHeight: -(height as i32),
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB,
            ..info.bmiHeader
        };
        let mut bytes: *mut c_void = null_mut();
        unsafe {
            let context = CreateCompatibleDC(null_mut());
            let bitmap = CreateDIBSection(context, &info, DIB_RGB_COLORS, &mut bytes, null_mut(), 0);
            if bitmap.is_null() {
                DeleteDC(context);
                return Err("not enough memory for a picture of the screen".to_string());
            }
            let previous = SelectObject(context, bitmap);
            Ok(Canvas { context, bitmap, previous, bytes: bytes.cast(), width, height })
        }
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        unsafe {
            SelectObject(self.context, self.previous);
            DeleteObject(self.bitmap);
            DeleteDC(self.context);
        }
    }
}

unsafe extern "system" fn collect(
    monitor: HMONITOR,
    _: HDC,
    _: *mut RECT,
    screens: LPARAM,
) -> windows_sys::core::BOOL {
    let screens = unsafe { &mut *(screens as *mut Vec<ScreenInfo>) };
    let mut info: MONITORINFOEXW = unsafe { std::mem::zeroed() };
    info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
    if unsafe { GetMonitorInfoW(monitor, (&raw mut info).cast()) } != 0 {
        let area = info.monitorInfo.rcMonitor;
        let name: Vec<u16> = info.szDevice.iter().copied().take_while(|&unit| unit != 0).collect();
        let name = String::from_utf16_lossy(&name);
        screens.push(ScreenInfo {
            index: 0,
            name: name.trim_start_matches(r"\\.\").to_string(),
            x: area.left,
            y: area.top,
            size: Size {
                width: (area.right - area.left) as u32,
                height: (area.bottom - area.top) as u32,
            },
            primary: info.monitorInfo.dwFlags & MONITORINFOF_PRIMARY != 0,
        });
    }
    1
}

impl Capture for Desktop {
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        let mut screens: Vec<ScreenInfo> = Vec::new();
        unsafe {
            EnumDisplayMonitors(null_mut(), null(), Some(collect), &raw mut screens as LPARAM)
        };
        if screens.is_empty() {
            return Err("this PC has no screen".to_string());
        }
        screens.sort_by_key(|screen| (!screen.primary, screen.x, screen.y));
        for (index, screen) in screens.iter_mut().enumerate() {
            screen.index = index as u32;
        }
        Ok(screens)
    }

    fn grab(&mut self, screen: &ScreenInfo, area: Area, _fresh: bool) -> Result<Grab, String> {
        if is_hidden() {
            return Ok(Grab::Hidden);
        }
        let Area { width, height, .. } = area;
        self.canvas.take_if(|canvas| (canvas.width, canvas.height) != (width, height));
        let canvas = match &mut self.canvas {
            Some(canvas) => canvas,
            empty => empty.insert(Canvas::new(width, height)?),
        };
        let copied = unsafe {
            let desktop = GetDC(null_mut());
            let copied = BitBlt(
                canvas.context,
                0,
                0,
                width as i32,
                height as i32,
                desktop,
                screen.x + area.x as i32,
                screen.y + area.y as i32,
                SRCCOPY | CAPTUREBLT,
            );
            GdiFlush();
            ReleaseDC(null_mut(), desktop);
            copied
        };
        if copied == 0 {
            // It fails while Windows is switching to such a desktop.
            return Ok(Grab::Hidden);
        }
        let length = width as usize * height as usize * 4;
        let bytes = unsafe { std::slice::from_raw_parts(canvas.bytes, length) }.to_vec();
        Ok(Grab::New(Pixels { width: width as usize, height: height as usize, bytes }))
    }

    fn pointer(&mut self, screen: &ScreenInfo) -> Option<(u32, u32)> {
        // Also while Windows hides it, for example after typing: this is where
        // a click goes.
        let mut place = POINT { x: 0, y: 0 };
        if unsafe { GetCursorPos(&mut place) } == 0 {
            return None;
        }
        let x = u32::try_from(place.x - screen.x).ok()?;
        let y = u32::try_from(place.y - screen.y).ok()?;
        (x < screen.size.width && y < screen.size.height).then_some((x, y))
    }

    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String> {
        if is_hidden() || unsafe { SetCursorPos(screen.x + x as i32, screen.y + y as i32) } == 0 {
            return Err(HIDDEN.to_string());
        }
        Ok(Response::PointerMoved)
    }
}
