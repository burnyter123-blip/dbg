use super::{Capture, Grab, HIDDEN, in_order, on_screen};
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use rdbg_screen::Pixels;
use windows::Win32::Foundation::{LPARAM, POINT, RECT};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::StationsAndDesktops::*;
use windows::Win32::UI::HiDpi::{DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE, SetThreadDpiAwarenessContext};
use windows::Win32::UI::WindowsAndMessaging::{GetCursorPos, MONITORINFOF_PRIMARY, SetCursorPos};
use windows::core::BOOL;

pub fn use_real_pixels() {
    unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE) };
}

fn is_hidden() -> bool {
    let desktop = unsafe { OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_READOBJECTS) };
    desktop.map(|desktop| unsafe { CloseDesktop(desktop) }).is_err()
}

#[derive(Default)]
pub struct Desktop {
    canvas: Option<Canvas>,
}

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
        let mut info = BITMAPINFO::default();
        info.bmiHeader = BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: width as i32,
            biHeight: -(height as i32),
            biPlanes: 1,
            biBitCount: 32,
            ..Default::default()
        };
        let mut bytes = std::ptr::null_mut();
        unsafe {
            let context = CreateCompatibleDC(None);
            let Ok(bitmap) = CreateDIBSection(Some(context), &info, DIB_RGB_COLORS, &mut bytes, None, 0) else {
                let _ = DeleteDC(context);
                return Err("not enough memory for a picture of the screen".to_string());
            };
            let previous = SelectObject(context, bitmap.into());
            Ok(Canvas { context, bitmap, previous, bytes: bytes.cast(), width, height })
        }
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        unsafe {
            SelectObject(self.context, self.previous);
            let _ = DeleteObject(self.bitmap.into());
            let _ = DeleteDC(self.context);
        }
    }
}

unsafe extern "system" fn collect(monitor: HMONITOR, _: HDC, _: *mut RECT, screens: LPARAM) -> BOOL {
    let screens = unsafe { &mut *(screens.0 as *mut Vec<ScreenInfo>) };
    let mut info = MONITORINFOEXW::default();
    info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
    if unsafe { GetMonitorInfoW(monitor, (&raw mut info).cast()) }.as_bool() {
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
    true.into()
}

impl Capture for Desktop {
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        let mut screens: Vec<ScreenInfo> = Vec::new();
        let _ = unsafe { EnumDisplayMonitors(None, None, Some(collect), LPARAM(&raw mut screens as isize)) };
        if screens.is_empty() {
            return Err("this PC has no screen".to_string());
        }
        Ok(in_order(screens))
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
            let desktop = GetDC(None);
            let copied = BitBlt(
                canvas.context,
                0,
                0,
                width as i32,
                height as i32,
                Some(desktop),
                screen.x + area.x as i32,
                screen.y + area.y as i32,
                SRCCOPY | CAPTUREBLT,
            );
            let _ = GdiFlush();
            ReleaseDC(None, desktop);
            copied
        };
        if copied.is_err() {
            return Ok(Grab::Hidden);
        }
        let length = width as usize * height as usize * 4;
        let bytes = unsafe { std::slice::from_raw_parts(canvas.bytes, length) }.to_vec();
        Ok(Grab::New(Pixels { width: width as usize, height: height as usize, bytes }))
    }

    fn pointer(&mut self, screen: &ScreenInfo) -> Option<(u32, u32)> {
        let mut place = POINT::default();
        unsafe { GetCursorPos(&mut place) }.ok()?;
        on_screen(screen, place.x, place.y)
    }

    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String> {
        if is_hidden() || unsafe { SetCursorPos(screen.x + x as i32, screen.y + y as i32) }.is_err() {
            return Err(HIDDEN.to_string());
        }
        Ok(Response::PointerMoved)
    }
}
