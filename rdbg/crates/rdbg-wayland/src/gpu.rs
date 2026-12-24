//! Puts the layers of a monitor together on the graphics card that shows them.
//! Only the card can read its own images: they are tiled and often compressed.

use std::ffi::{CStr, c_char, c_void};
use std::os::fd::AsRawFd;
use std::path::Path;
use std::ptr::null;

use anyhow::{Context, Result, ensure};
use glow::HasContext;
use khronos_egl as egl;

use crate::card::{Image, Layer};
use crate::geometry::{Corners, Transform};
use crate::protocol::{Area, Frame};

type Egl = egl::DynamicInstance<egl::EGL1_4>;

const PLATFORM_DEVICE: egl::Enum = 0x313F;
const DRM_DEVICE_FILE: egl::Int = 0x3233;
const LINUX_DMA_BUF: egl::Enum = 0x3270;
const LINUX_DRM_FOURCC: egl::Int = 0x3271;
/// Descriptor, offset, pitch and the halves of the modifier, for each plane.
const PLANE_ATTRIBUTES: [[egl::Int; 5]; 4] = [
    [0x3272, 0x3273, 0x3274, 0x3443, 0x3444],
    [0x3275, 0x3276, 0x3277, 0x3445, 0x3446],
    [0x3278, 0x3279, 0x327A, 0x3447, 0x3448],
    [0x3440, 0x3441, 0x3442, 0x3449, 0x344A],
];
const TEXTURE_EXTERNAL: u32 = 0x8D65;

type QueryDevices = unsafe extern "system" fn(egl::Int, *mut *mut c_void, *mut egl::Int) -> egl::Boolean;
type QueryDeviceString = unsafe extern "system" fn(*mut c_void, egl::Int) -> *const c_char;
type GetPlatformDisplay = unsafe extern "system" fn(egl::Enum, *mut c_void, *const egl::Int) -> *mut c_void;
type CreateImage =
    unsafe extern "system" fn(*mut c_void, *mut c_void, egl::Enum, *mut c_void, *const egl::Int) -> *mut c_void;
type DestroyImage = unsafe extern "system" fn(*mut c_void, *mut c_void) -> egl::Boolean;
type ImageTargetTexture = unsafe extern "system" fn(u32, *mut c_void);

const VERTEX_SHADER: &str = "
attribute vec2 place;
attribute vec2 source;
varying highp vec2 position;
void main() {
    position = source;
    gl_Position = vec4(place, 0.0, 1.0);
}";

/// The agent wants blue first.
const FRAGMENT_SHADER: &str = "
#extension GL_OES_EGL_image_external : require
precision highp float;
uniform samplerExternalOES image;
varying highp vec2 position;
void main() {
    gl_FragColor = texture2D(image, position).bgra;
}";

pub struct Gpu {
    // Dropped last: it contains the library.
    display: egl::Display,
    gl: glow::Context,
    create_image: CreateImage,
    destroy_image: DestroyImage,
    image_target_texture: ImageTargetTexture,
    target: glow::Texture,
    target_size: (u32, u32),
    egl: Egl,
}

/// # Safety
/// `F` has to be the type of the function.
unsafe fn function<F: Copy>(egl: &Egl, name: &str) -> Result<F> {
    let address = egl
        .get_proc_address(name)
        .with_context(|| format!("the graphics driver has no {name}"))?;
    assert_eq!(size_of::<F>(), size_of_val(&address));
    // SAFETY: both are function pointers.
    Ok(unsafe { std::mem::transmute_copy(&address) })
}

fn find_display(egl: &Egl, card: &Path) -> Result<egl::Display> {
    // SAFETY: the types are those of EGL_EXT_device_enumeration,
    // EGL_EXT_device_query and EGL_EXT_platform_base.
    unsafe {
        let query_devices: QueryDevices = function(egl, "eglQueryDevicesEXT")?;
        let query_string: QueryDeviceString = function(egl, "eglQueryDeviceStringEXT")?;
        let get_display: GetPlatformDisplay = function(egl, "eglGetPlatformDisplayEXT")?;
        let mut devices = [std::ptr::null_mut(); 16];
        let mut count = 0;
        ensure!(
            query_devices(devices.len() as egl::Int, devices.as_mut_ptr(), &mut count) == egl::TRUE,
            "the graphics driver does not list its cards"
        );
        let device = devices[..count as usize]
            .iter()
            .copied()
            .find(|&device| {
                let file = query_string(device, DRM_DEVICE_FILE);
                !file.is_null() && Path::new(&*CStr::from_ptr(file).to_string_lossy()) == card
            })
            .with_context(|| format!("no graphics driver for {}", card.display()))?;
        // An unknown string is an error that would be found later.
        egl.get_error();
        let display = get_display(PLATFORM_DEVICE, device, null());
        ensure!(!display.is_null(), "the graphics driver does not work without a desktop");
        Ok(egl::Display::from_ptr(display))
    }
}

impl Gpu {
    pub fn open(card: &Path) -> Result<Self> {
        // SAFETY: runs the initialization of the graphics library of this PC.
        let egl = unsafe { Egl::load_required() }
            .map_err(|error| anyhow::anyhow!("{error}"))
            .context("loading the graphics driver")?;
        let display = find_display(&egl, card)?;
        egl.initialize(display).context("starting the graphics driver")?;
        egl.bind_api(egl::OPENGL_ES_API)?;
        let any_surface = [egl::SURFACE_TYPE, 0, egl::RENDERABLE_TYPE, egl::OPENGL_ES2_BIT, egl::NONE];
        let config = egl
            .choose_first_config(display, &any_surface)?
            .context("the graphics driver has no OpenGL ES")?;
        let context =
            egl.create_context(display, config, None, &[egl::CONTEXT_CLIENT_VERSION, 2, egl::NONE])?;
        egl.make_current(display, None, None, Some(context))?;
        // SAFETY: the context stays current on this thread. The types are those
        // of EGL_KHR_image_base and GL_OES_EGL_image.
        unsafe {
            let gl = glow::Context::from_loader_function(|name| {
                egl.get_proc_address(name).map_or(null(), |address| address as *const c_void)
            });
            let target = prepare(&gl).map_err(anyhow::Error::msg)?;
            Ok(Self {
                display,
                gl,
                create_image: function(&egl, "eglCreateImageKHR")?,
                destroy_image: function(&egl, "eglDestroyImageKHR")?,
                image_target_texture: function(&egl, "glEGLImageTargetTexture2DOES")?,
                target,
                target_size: (0, 0),
                egl,
            })
        }
    }

    pub fn draw(
        &mut self,
        layers: &[Layer],
        transform: Transform,
        panel: (u32, u32),
        area: Area,
        frame: &mut Frame,
    ) -> Result<()> {
        // SAFETY: the context is current, and `pixels` has room for the area.
        unsafe {
            self.resize(area.width, area.height)?;
            self.gl.clear(glow::COLOR_BUFFER_BIT);
            for (index, layer) in layers.iter().enumerate() {
                // The lowest one has nothing below, whatever its alpha says.
                if index == 0 {
                    self.gl.disable(glow::BLEND);
                } else {
                    self.gl.enable(glow::BLEND);
                }
                let corners = Corners::new(layer.place, layer.rotation, transform, panel);
                self.draw_layer(layer, &vertices(layer, &corners, area))?;
            }
            frame.width = area.width;
            frame.height = area.height;
            frame.pixels.resize(area.width as usize * area.height as usize * 4, 0);
            self.gl.read_pixels(
                0,
                0,
                area.width as i32,
                area.height as i32,
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelPackData::Slice(Some(&mut frame.pixels)),
            );
            let error = self.gl.get_error();
            ensure!(error == glow::NO_ERROR, "the graphics card did not draw the screen ({error:#x})");
        }
        Ok(())
    }

    unsafe fn resize(&mut self, width: u32, height: u32) -> Result<()> {
        if self.target_size == (width, height) {
            return Ok(());
        }
        unsafe {
            self.gl.bind_texture(glow::TEXTURE_2D, Some(self.target));
            self.gl.tex_image_2d(
                glow::TEXTURE_2D,
                0,
                glow::RGBA as i32,
                width as i32,
                height as i32,
                0,
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelUnpackData::Slice(None),
            );
            self.gl.framebuffer_texture_2d(
                glow::FRAMEBUFFER,
                glow::COLOR_ATTACHMENT0,
                glow::TEXTURE_2D,
                Some(self.target),
                0,
            );
            ensure!(
                self.gl.check_framebuffer_status(glow::FRAMEBUFFER) == glow::FRAMEBUFFER_COMPLETE,
                "the graphics card has no room for a picture of {width} x {height}"
            );
            self.gl.viewport(0, 0, width as i32, height as i32);
        }
        self.target_size = (width, height);
        Ok(())
    }

    unsafe fn draw_layer(&self, layer: &Layer, vertices: &[f32; 16]) -> Result<()> {
        let attributes = image_attributes(&layer.image);
        unsafe {
            let image = (self.create_image)(
                self.display.as_ptr(),
                egl::NO_CONTEXT,
                LINUX_DMA_BUF,
                std::ptr::null_mut(),
                attributes.as_ptr(),
            );
            if image.is_null() {
                let reason = self.egl.get_error().map_or_else(String::new, |error| format!(" ({error})"));
                anyhow::bail!("the graphics card cannot read the picture of the screen{reason}");
            }
            let texture = self.gl.create_texture().map_err(anyhow::Error::msg)?;
            self.gl.bind_texture(TEXTURE_EXTERNAL, Some(texture));
            for (parameter, value) in [
                (glow::TEXTURE_MIN_FILTER, glow::LINEAR),
                (glow::TEXTURE_MAG_FILTER, glow::LINEAR),
                (glow::TEXTURE_WRAP_S, glow::CLAMP_TO_EDGE),
                (glow::TEXTURE_WRAP_T, glow::CLAMP_TO_EDGE),
            ] {
                self.gl.tex_parameter_i32(TEXTURE_EXTERNAL, parameter, value as i32);
            }
            (self.image_target_texture)(TEXTURE_EXTERNAL, image);
            let bytes: Vec<u8> = vertices.iter().flat_map(|value| value.to_ne_bytes()).collect();
            self.gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, &bytes, glow::STREAM_DRAW);
            self.gl.draw_arrays(glow::TRIANGLE_STRIP, 0, 4);
            self.gl.delete_texture(texture);
            (self.destroy_image)(self.display.as_ptr(), image);
        }
        Ok(())
    }
}

impl Drop for Gpu {
    fn drop(&mut self) {
        let _ = self.egl.make_current(self.display, None, None, None);
        let _ = self.egl.terminate(self.display);
    }
}

/// Everything that stays the same for all pictures.
unsafe fn prepare(gl: &glow::Context) -> Result<glow::Texture, String> {
    unsafe {
        let program = gl.create_program()?;
        for (kind, source) in [(glow::VERTEX_SHADER, VERTEX_SHADER), (glow::FRAGMENT_SHADER, FRAGMENT_SHADER)] {
            let shader = gl.create_shader(kind)?;
            gl.shader_source(shader, source);
            gl.compile_shader(shader);
            if !gl.get_shader_compile_status(shader) {
                return Err(gl.get_shader_info_log(shader));
            }
            gl.attach_shader(program, shader);
        }
        gl.bind_attrib_location(program, 0, "place");
        gl.bind_attrib_location(program, 1, "source");
        gl.link_program(program);
        if !gl.get_program_link_status(program) {
            return Err(gl.get_program_info_log(program));
        }
        gl.use_program(Some(program));

        gl.bind_buffer(glow::ARRAY_BUFFER, Some(gl.create_buffer()?));
        for attribute in [0, 1] {
            gl.enable_vertex_attrib_array(attribute);
            gl.vertex_attrib_pointer_f32(attribute, 2, glow::FLOAT, false, 16, attribute as i32 * 8);
        }
        gl.bind_framebuffer(glow::FRAMEBUFFER, Some(gl.create_framebuffer()?));
        // Colours of planes are already multiplied with their alpha.
        gl.blend_func(glow::ONE, glow::ONE_MINUS_SRC_ALPHA);
        gl.clear_color(0.0, 0.0, 0.0, 1.0);
        gl.create_texture()
    }
}

/// Place in the picture and in the image, for each corner.
fn vertices(layer: &Layer, corners: &Corners, area: Area) -> [f32; 16] {
    let Corners { origin, right, down } = *corners;
    let opposite = (right.0 + down.0 - origin.0, right.1 + down.1 - origin.1);
    let mut vertices = [0.0; 16];
    let points = [(origin, 0.0, 0.0), (right, 1.0, 0.0), (down, 0.0, 1.0), (opposite, 1.0, 1.0)];
    for (vertex, ((x, y), across, below)) in vertices.as_chunks_mut::<4>().0.iter_mut().zip(points) {
        let (width, height) = (f64::from(layer.image.size.0), f64::from(layer.image.size.1));
        // The first row that is read is the one at -1.
        vertex[0] = ((x - f64::from(area.x)) / f64::from(area.width) * 2.0 - 1.0) as f32;
        vertex[1] = ((y - f64::from(area.y)) / f64::from(area.height) * 2.0 - 1.0) as f32;
        vertex[2] = ((layer.source.x + across * layer.source.width) / width) as f32;
        vertex[3] = ((layer.source.y + below * layer.source.height) / height) as f32;
    }
    vertices
}

fn image_attributes(image: &Image) -> Vec<egl::Int> {
    let mut attributes = vec![
        egl::WIDTH,
        image.size.0 as egl::Int,
        egl::HEIGHT,
        image.size.1 as egl::Int,
        LINUX_DRM_FOURCC,
        image.format as egl::Int,
    ];
    for (plane, names) in image.planes.iter().zip(PLANE_ATTRIBUTES) {
        let [descriptor, offset, pitch, modifier_low, modifier_high] = names;
        attributes.extend([descriptor, plane.memory.as_raw_fd()]);
        attributes.extend([offset, plane.offset as egl::Int]);
        attributes.extend([pitch, plane.pitch as egl::Int]);
        if let Some(modifier) = image.modifier {
            attributes.extend([modifier_low, modifier as u32 as egl::Int]);
            attributes.extend([modifier_high, (modifier >> 32) as u32 as egl::Int]);
        }
    }
    attributes.push(egl::NONE);
    attributes
}
