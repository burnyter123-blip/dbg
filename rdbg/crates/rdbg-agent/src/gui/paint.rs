//! Draws in the style of Fluent 2 (WinUI 3) with what Windows itself brings:
//! Direct2D, DirectWrite, the Segoe fonts and the colours of the user.

use std::cell::Cell;
use std::ffi::c_void;
use windows::UI::ViewManagement::{UIColorType, UISettings};
use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::Globalization::GetUserDefaultLocaleName;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Registry::{HKEY_CURRENT_USER, RRF_RT_REG_DWORD, RegGetValueW};
use windows::Win32::UI::Accessibility::{HCF_HIGHCONTRASTON, HIGHCONTRASTW};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{Interface, PCWSTR, Result, w};
use windows_numerics::{Matrix3x2, Vector2};

/// Red, green, blue and opacity.
pub type Color = D2D1_COLOR_F;

const fn rgba(color: u32) -> Color {
    Color {
        r: (color >> 24) as f32 / 255.0,
        g: (color >> 16 & 255) as f32 / 255.0,
        b: (color >> 8 & 255) as f32 / 255.0,
        a: (color & 255) as f32 / 255.0,
    }
}

/// The names are those of the WinUI theme resources.
#[derive(Clone, Copy)]
pub struct Theme {
    pub dark: bool,
    pub high_contrast: bool,
    /// Behind everything where there is no Mica.
    pub solid: Color,
    pub text: Color,
    pub text_secondary: Color,
    pub card: Color,
    pub card_stroke: Color,
    pub control: Color,
    pub control_hover: Color,
    pub control_pressed: Color,
    pub control_stroke: Color,
    pub control_stroke_bottom: Color,
    pub accent: Color,
    pub on_accent: Color,
    pub subtle: Color,
    pub success: Color,
    pub caution: Color,
    pub caution_fill: Color,
    pub critical: Color,
}

impl Theme {
    pub fn current() -> Self {
        if high_contrast() {
            return Self::high_contrast();
        }
        let dark = !registry_flag(w!("AppsUseLightTheme"), true);
        let accent = accent(dark);
        if dark {
            Self {
                dark,
                high_contrast: false,
                solid: rgba(0x202020ff),
                text: rgba(0xffffffff),
                text_secondary: rgba(0xffffffc5),
                card: rgba(0xffffff0d),
                card_stroke: rgba(0x00000019),
                control: rgba(0xffffff0f),
                control_hover: rgba(0xffffff15),
                control_pressed: rgba(0xffffff08),
                control_stroke: rgba(0xffffff12),
                control_stroke_bottom: rgba(0xffffff18),
                accent,
                on_accent: rgba(0x000000ff),
                subtle: rgba(0xffffff0f),
                success: rgba(0x6ccb5fff),
                caution: rgba(0xfce100ff),
                caution_fill: rgba(0x433519ff),
                critical: rgba(0xff99a4ff),
            }
        } else {
            Self {
                dark,
                high_contrast: false,
                solid: rgba(0xf3f3f3ff),
                text: rgba(0x000000e4),
                text_secondary: rgba(0x0000009e),
                card: rgba(0xffffffb3),
                card_stroke: rgba(0x0000000f),
                control: rgba(0xffffffb3),
                control_hover: rgba(0xf9f9f980),
                control_pressed: rgba(0xf9f9f94d),
                control_stroke: rgba(0x0000000f),
                control_stroke_bottom: rgba(0x00000029),
                accent,
                on_accent: rgba(0xffffffff),
                subtle: rgba(0x00000009),
                success: rgba(0x0f7b0fff),
                caution: rgba(0x9d5d00ff),
                caution_fill: rgba(0xfff4ceff),
                critical: rgba(0xc42b1cff),
            }
        }
    }

    /// The user's own colours, and no others.
    fn high_contrast() -> Self {
        let system = |index| {
            let color = unsafe { GetSysColor(index) };
            rgba((color & 255) << 24 | (color >> 8 & 255) << 16 | (color >> 16 & 255) << 8 | 255)
        };
        let (window, text) = (system(COLOR_WINDOW), system(COLOR_WINDOWTEXT));
        let (chosen, on_chosen) = (system(COLOR_HIGHLIGHT), system(COLOR_HIGHLIGHTTEXT));
        let button = system(COLOR_BTNFACE);
        Self {
            dark: window.r + window.g + window.b < 1.5,
            high_contrast: true,
            solid: window,
            text,
            text_secondary: text,
            card: window,
            card_stroke: text,
            control: button,
            control_hover: button,
            control_pressed: button,
            control_stroke: text,
            control_stroke_bottom: text,
            accent: chosen,
            on_accent: on_chosen,
            subtle: button,
            success: text,
            caution: text,
            caution_fill: window,
            critical: text,
        }
    }
}

fn high_contrast() -> bool {
    let mut state = HIGHCONTRASTW { cbSize: size_of::<HIGHCONTRASTW>() as u32, ..Default::default() };
    let asked = unsafe {
        SystemParametersInfoW(SPI_GETHIGHCONTRAST, state.cbSize, Some((&raw mut state).cast()), Default::default())
    };
    asked.is_ok() && state.dwFlags.contains(HCF_HIGHCONTRASTON)
}

fn registry_flag(name: PCWSTR, otherwise: bool) -> bool {
    let (mut value, mut size) = (0u32, 4u32);
    let read = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"),
            name,
            RRF_RT_REG_DWORD,
            None,
            Some((&raw mut value).cast::<c_void>()),
            Some(&mut size),
        )
    };
    if read.is_ok() { value != 0 } else { otherwise }
}

fn accent(dark: bool) -> Color {
    // The shades WinUI uses for its accent on light and on dark.
    let shade = if dark { UIColorType::AccentLight2 } else { UIColorType::AccentDark1 };
    match UISettings::new().and_then(|settings| settings.GetColorValue(shade)) {
        Ok(color) => rgba(u32::from_be_bytes([color.R, color.G, color.B, 255])),
        Err(_) => rgba(if dark { 0x60cdffff } else { 0x005fb8ff }),
    }
}

/// Whether the user wants things to move.
pub fn animations() -> bool {
    let mut on = windows::core::BOOL(1);
    let _ = unsafe {
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some((&raw mut on).cast()), Default::default())
    };
    on.as_bool()
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    pub fn inset(self, by: f32) -> Self {
        Self::new(self.x + by, self.y + by, self.w - 2.0 * by, self.h - 2.0 * by)
    }

    fn d2d(self) -> D2D_RECT_F {
        D2D_RECT_F { left: self.x, top: self.y, right: self.x + self.w, bottom: self.y + self.h }
    }
}

#[derive(Clone, Copy, PartialEq)]
pub enum Align {
    Left,
    Center,
    Right,
}

/// The steps of the Fluent type ramp that the window uses.
pub struct Fonts {
    pub caption: IDWriteTextFormat,
    pub body: IDWriteTextFormat,
    pub body_strong: IDWriteTextFormat,
    pub subtitle: IDWriteTextFormat,
    pub log: IDWriteTextFormat,
    pub icon: IDWriteTextFormat,
    pub icon_large: IDWriteTextFormat,
}

pub struct Painter {
    d2d: ID2D1Factory,
    write: IDWriteFactory,
    target: ID2D1DCRenderTarget,
    round: ID2D1StrokeStyle,
    pub fonts: Fonts,
    pub theme: Cell<Theme>,
    /// Pixels per unit.
    pub scale: Cell<f32>,
    pub mica: Cell<bool>,
}

impl Painter {
    pub fn new() -> Result<Self> {
        unsafe {
            let d2d: ID2D1Factory = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
            let write: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
            let target = d2d.CreateDCRenderTarget(&D2D1_RENDER_TARGET_PROPERTIES {
                // Remote desktops and virtual machines have no better one.
                r#type: D2D1_RENDER_TARGET_TYPE_SOFTWARE,
                pixelFormat: D2D1_PIXEL_FORMAT {
                    format: DXGI_FORMAT_B8G8R8A8_UNORM,
                    alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED,
                },
                dpiX: 96.0,
                dpiY: 96.0,
                ..Default::default()
            })?;
            let round = d2d.CreateStrokeStyle(
                &D2D1_STROKE_STYLE_PROPERTIES {
                    startCap: D2D1_CAP_STYLE_ROUND,
                    endCap: D2D1_CAP_STYLE_ROUND,
                    ..Default::default()
                },
                None,
            )?;
            let fonts = fonts(&write)?;
            Ok(Self {
                d2d,
                write,
                target,
                round,
                fonts,
                theme: Cell::new(Theme::current()),
                scale: Cell::new(1.0),
                mica: Cell::new(false),
            })
        }
    }

    /// Draws `area` (in pixels) of a page whose corner is at `origin`, without
    /// flicker and with its opacity, which lets Mica shine through.
    pub fn paint(&self, dc: HDC, area: RECT, origin: (i32, i32), draw: impl FnOnce(&Canvas)) -> Result<()> {
        let (width, height) = (area.right - area.left, area.bottom - area.top);
        if width <= 0 || height <= 0 {
            return Ok(());
        }
        unsafe {
            let info = BITMAPINFO {
                bmiHeader: BITMAPINFOHEADER {
                    biSize: size_of::<BITMAPINFOHEADER>() as u32,
                    biWidth: width,
                    biHeight: -height,
                    biPlanes: 1,
                    biBitCount: 32,
                    ..Default::default()
                },
                ..Default::default()
            };
            let mut bits = std::ptr::null_mut();
            let bitmap = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0)?;
            let memory = CreateCompatibleDC(Some(dc));
            let before = SelectObject(memory, bitmap.into());
            let result = self.draw(memory, width, height, (area.left + origin.0, area.top + origin.1), draw);
            let _ = BitBlt(dc, area.left, area.top, width, height, Some(memory), 0, 0, SRCCOPY);
            SelectObject(memory, before);
            let _ = DeleteDC(memory);
            let _ = DeleteObject(bitmap.into());
            result
        }
    }

    unsafe fn draw(
        &self,
        memory: HDC,
        width: i32,
        height: i32,
        corner: (i32, i32),
        draw: impl FnOnce(&Canvas),
    ) -> Result<()> {
        unsafe {
            self.target.BindDC(memory, &RECT { left: 0, top: 0, right: width, bottom: height })?;
            self.target.BeginDraw();
            let scale = self.scale.get();
            self.target.SetTransform(&Matrix3x2 {
                M11: scale,
                M12: 0.0,
                M21: 0.0,
                M22: scale,
                M31: -corner.0 as f32,
                M32: -corner.1 as f32,
            });
            self.target.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            let theme = self.theme.get();
            let behind = if self.mica.get() { rgba(0) } else { theme.solid };
            self.target.Clear(Some(&behind));
            let brush = self.target.CreateSolidColorBrush(&theme.text, None)?;
            draw(&Canvas { painter: self, brush, theme });
            self.target.EndDraw(None, None)
        }
    }

    fn layout(&self, text: &str, font: &IDWriteTextFormat, width: f32, height: f32, wrap: bool) -> Result<IDWriteTextLayout> {
        let text: Vec<u16> = text.encode_utf16().collect();
        unsafe {
            let layout = self.write.CreateTextLayout(&text, font, width.max(1.0), height)?;
            if wrap {
                layout.SetWordWrapping(DWRITE_WORD_WRAPPING_EMERGENCY_BREAK)?;
            } else {
                layout.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP)?;
                let dots = self.write.CreateEllipsisTrimmingSign(font)?;
                let trimming = DWRITE_TRIMMING { granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER, ..Default::default() };
                layout.SetTrimming(&trimming, &dots)?;
            }
            Ok(layout)
        }
    }

    /// How large the text becomes in a column of this width.
    pub fn measure(&self, text: &str, font: &IDWriteTextFormat, width: f32, wrap: bool) -> (f32, f32) {
        let mut size = DWRITE_TEXT_METRICS::default();
        match self.layout(text, font, width, 10_000.0, wrap) {
            Ok(layout) if unsafe { layout.GetMetrics(&mut size) }.is_ok() => (size.widthIncludingTrailingWhitespace, size.height),
            _ => (0.0, 20.0),
        }
    }
}

fn fonts(write: &IDWriteFactory) -> Result<Fonts> {
    unsafe {
        let mut installed = None;
        write.GetSystemFontCollection(&mut installed, false)?;
        // Windows 10 has the older of each pair.
        let first = |names: [PCWSTR; 2]| {
            let (mut index, mut exists) = (0, windows::core::BOOL(0));
            let found = installed
                .as_ref()
                .is_some_and(|all| all.FindFamilyName(names[0], &mut index, &mut exists).is_ok() && exists.as_bool());
            names[if found { 0 } else { 1 }]
        };
        let text = first([w!("Segoe UI Variable"), w!("Segoe UI")]);
        let code = first([w!("Cascadia Mono"), w!("Consolas")]);
        let icons = first([w!("Segoe Fluent Icons"), w!("Segoe MDL2 Assets")]);
        let mut locale = [0u16; 85];
        GetUserDefaultLocaleName(&mut locale);
        let format = |family, weight, size| {
            write.CreateTextFormat(
                family,
                None,
                weight,
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                size,
                PCWSTR(locale.as_ptr()),
            )
        };
        Ok(Fonts {
            caption: format(text, DWRITE_FONT_WEIGHT_NORMAL, 12.0)?,
            body: format(text, DWRITE_FONT_WEIGHT_NORMAL, 14.0)?,
            body_strong: format(text, DWRITE_FONT_WEIGHT_SEMI_BOLD, 14.0)?,
            subtitle: format(text, DWRITE_FONT_WEIGHT_SEMI_BOLD, 20.0)?,
            log: format(code, DWRITE_FONT_WEIGHT_NORMAL, 12.0)?,
            icon: format(icons, DWRITE_FONT_WEIGHT_NORMAL, 16.0)?,
            icon_large: format(icons, DWRITE_FONT_WEIGHT_NORMAL, 22.0)?,
        })
    }
}

/// A page being drawn, in units of 1/96 inch.
pub struct Canvas<'a> {
    painter: &'a Painter,
    brush: ID2D1SolidColorBrush,
    pub theme: Theme,
}

impl Canvas<'_> {
    pub fn fonts(&self) -> &Fonts {
        &self.painter.fonts
    }

    fn color(&self, color: Color) -> &ID2D1SolidColorBrush {
        unsafe { self.brush.SetColor(&color) };
        &self.brush
    }

    pub fn fill(&self, area: Rect, radius: f32, color: Color) {
        let shape = D2D1_ROUNDED_RECT { rect: area.d2d(), radiusX: radius, radiusY: radius };
        unsafe { self.painter.target.FillRoundedRectangle(&shape, self.color(color)) };
    }

    /// A line of the given width just inside the area.
    pub fn stroke(&self, area: Rect, radius: f32, color: Color, width: f32) {
        let shape = D2D1_ROUNDED_RECT { rect: area.inset(width / 2.0).d2d(), radiusX: radius, radiusY: radius };
        unsafe { self.painter.target.DrawRoundedRectangle(&shape, self.color(color), width, None) };
    }

    pub fn line(&self, x: f32, y: f32, width: f32, color: Color) {
        self.fill(Rect::new(x, y, width, 1.0), 0.0, color);
    }

    pub fn circle(&self, area: Rect, color: Color) {
        self.fill(area, area.w / 2.0, color);
    }

    fn place(&self, layout: Result<IDWriteTextLayout>, area: Rect, color: Color, align: Align, middle: bool) {
        let Ok(layout) = layout else { return };
        unsafe {
            let _ = layout.SetTextAlignment(match align {
                Align::Left => DWRITE_TEXT_ALIGNMENT_LEADING,
                Align::Center => DWRITE_TEXT_ALIGNMENT_CENTER,
                Align::Right => DWRITE_TEXT_ALIGNMENT_TRAILING,
            });
            if middle {
                let _ = layout.SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
            }
            self.painter.target.DrawTextLayout(
                Vector2 { X: area.x, Y: area.y },
                &layout,
                self.color(color),
                D2D1_DRAW_TEXT_OPTIONS_CLIP | D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT,
            );
        }
    }

    /// One line in the middle of the height, with dots where it is too long.
    pub fn text(&self, text: &str, font: &IDWriteTextFormat, area: Rect, color: Color, align: Align) {
        self.place(self.painter.layout(text, font, area.w, area.h, false), area, color, align, true);
    }

    /// As many lines as it takes, from the top.
    pub fn paragraph(&self, text: &str, font: &IDWriteTextFormat, area: Rect, color: Color) {
        self.place(self.painter.layout(text, font, area.w, area.h, true), area, color, Align::Left, false);
    }

    pub fn icon(&self, glyph: char, area: Rect, color: Color) {
        self.text(glyph.encode_utf8(&mut [0; 4]), &self.fonts().icon, area, color, Align::Center);
    }

    pub fn icon_large(&self, glyph: char, area: Rect, color: Color) {
        self.text(glyph.encode_utf8(&mut [0; 4]), &self.fonts().icon_large, area, color, Align::Center);
    }

    /// Part of a circle, in turns from the top: the ring of something under way.
    pub fn arc(&self, area: Rect, from: f32, length: f32, color: Color, width: f32) {
        let radius = (area.w - width) / 2.0;
        let point = |turns: f32| {
            let angle = turns * std::f32::consts::TAU;
            Vector2 {
                X: area.x + area.w / 2.0 + radius * angle.sin(),
                Y: area.y + area.h / 2.0 - radius * angle.cos(),
            }
        };
        let draw = || -> Result<()> {
            unsafe {
                let shape = self.painter.d2d.CreatePathGeometry()?;
                let pen = shape.Open()?;
                pen.BeginFigure(point(from), D2D1_FIGURE_BEGIN_HOLLOW);
                pen.AddArc(&D2D1_ARC_SEGMENT {
                    point: point(from + length),
                    size: D2D_SIZE_F { width: radius, height: radius },
                    rotationAngle: 0.0,
                    sweepDirection: D2D1_SWEEP_DIRECTION_CLOCKWISE,
                    arcSize: if length > 0.5 { D2D1_ARC_SIZE_LARGE } else { D2D1_ARC_SIZE_SMALL },
                });
                pen.EndFigure(D2D1_FIGURE_END_OPEN);
                pen.Close()?;
                self.painter.target.DrawGeometry(&shape.cast::<ID2D1Geometry>()?, self.color(color), width, &self.painter.round);
            }
            Ok(())
        };
        let _ = draw();
    }
}

/// The colour as GDI writes it, mixed with what is behind it.
pub fn gdi_color(over: Color, behind: Color) -> windows::Win32::Foundation::COLORREF {
    let mix = |above: f32, below: f32| ((above * over.a + below * (1.0 - over.a)) * 255.0).round() as u32;
    windows::Win32::Foundation::COLORREF(
        mix(over.r, behind.r) | mix(over.g, behind.g) << 8 | mix(over.b, behind.b) << 16,
    )
}

/// The frame of the window: Mica, and a title bar in the same colours.
pub fn dress(window: HWND, theme: &Theme) -> bool {
    use windows::Win32::Graphics::Dwm::*;
    use windows::Win32::UI::Controls::MARGINS;
    let set = |attribute, value: i32| unsafe {
        DwmSetWindowAttribute(window, attribute, (&raw const value).cast(), 4).is_ok()
    };
    set(DWMWA_USE_IMMERSIVE_DARK_MODE, theme.dark as i32);
    let wanted = !theme.high_contrast && registry_flag(w!("EnableTransparency"), true);
    let backdrop = if wanted { DWMSBT_MAINWINDOW } else { DWMSBT_NONE };
    // Fails before Windows 11 22H2, which then keeps the plain colour.
    let mica = set(DWMWA_SYSTEMBACKDROP_TYPE, backdrop.0) && wanted;
    let all = if mica { -1 } else { 0 };
    let margins = MARGINS { cxLeftWidth: all, cxRightWidth: all, cyTopHeight: all, cyBottomHeight: all };
    mica && unsafe { DwmExtendFrameIntoClientArea(window, &margins) }.is_ok()
}
