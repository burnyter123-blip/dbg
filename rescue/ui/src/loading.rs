use crate::platform::picture::white_where;
use crate::{Loading, Theme};
use slint::{ComponentHandle, Global, Image};

include!(concat!(env!("OUT_DIR"), "/logos.rs"));

fn logo(sizes: [Logo; 2], scale: usize) -> Image {
    let (width, height, alphas) = sizes[scale - 1];
    white_where(width, height, alphas.iter().copied())
}

pub fn header_logo(scale: usize) -> Image {
    logo(LOGO_92, scale)
}

pub fn set_logo<'a, Component: ComponentHandle>(component: &'a Component, scale: usize)
where
    Theme<'a>: Global<'a, Component>,
    Loading<'a>: Global<'a, Component>,
{
    component.global::<Theme>().set_scale(scale as i32);
    component.global::<Loading>().set_logo(logo(LOGO_230, scale));
}
