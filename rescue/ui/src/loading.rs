use crate::platform::picture::Alpha;
use crate::{Loading, Theme};
use slint::{ComponentHandle, Global};

include!(concat!(env!("OUT_DIR"), "/logos.rs"));

const INK: (u8, u8, u8) = (0xfa, 0xfa, 0xfa);

pub fn logo(scale: usize) -> slint::Image {
    let alpha = if scale == 1 { LOGO_230_1 } else { LOGO_230_2 };
    alpha.image(INK.0, INK.1, INK.2)
}

pub fn header_logo(scale: usize) -> slint::Image {
    let alpha = if scale == 1 { LOGO_92_1 } else { LOGO_92_2 };
    alpha.image(INK.0, INK.1, INK.2)
}

pub fn set_logo<'a, Component: ComponentHandle>(component: &'a Component, scale: usize)
where
    Theme<'a>: Global<'a, Component>,
    Loading<'a>: Global<'a, Component>,
{
    component.global::<Theme>().set_scale(scale as i32);
    component.global::<Loading>().set_logo(logo(scale));
}
