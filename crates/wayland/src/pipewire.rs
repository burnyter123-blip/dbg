//! The part of libpipewire that is used here, opened at run time so that a PC
//! without it gives an error message instead of a loader failure. All of it
//! exists since PipeWire 0.3.48, and the structures are part of its stable
//! binary interface.

use std::ffi::{c_char, c_int, c_void};

use anyhow::{Context, Result};
use libloading::Library;

const LIBRARY_NAME: &str = "libpipewire-0.3.so.0";

pub const DIRECTION_INPUT: c_int = 0;
pub const STREAM_AUTOCONNECT: c_int = 1 << 0;
pub const STREAM_DO_NOT_RECONNECT: c_int = 1 << 7;
pub const STREAM_STATE_ERROR: c_int = -1;
pub const STREAM_STATE_UNCONNECTED: c_int = 0;
pub const CHUNK_CORRUPTED: i32 = 1;
pub const DATA_MEMORY_POINTER: u32 = 1;
pub const DATA_MEMORY_FILE: u32 = 2;

macro_rules! opaque {
    ($($name:ident),*) => {
        $(#[repr(C)] pub struct $name { _private: [u8; 0] })*
    };
}
opaque!(ThreadLoop, Loop, ClientContext, Core, Properties, Stream);

#[repr(C)]
pub struct DictionaryItem {
    pub key: *const c_char,
    pub value: *const c_char,
}

#[repr(C)]
pub struct Dictionary {
    pub flags: u32,
    pub item_count: u32,
    pub items: *const DictionaryItem,
}

/// `struct spa_hook`, filled in by the library.
#[repr(C)]
#[derive(Default)]
pub struct Hook([usize; 6]);

#[repr(C)]
pub struct Buffer {
    pub contents: *const BufferContents,
    pub user_data: *mut c_void,
}

#[repr(C)]
pub struct BufferContents {
    pub metadata_count: u32,
    pub data_count: u32,
    pub metadata: *const c_void,
    pub data: *const Data,
}

#[repr(C)]
pub struct Data {
    pub kind: u32,
    pub flags: u32,
    pub file_descriptor: i64,
    pub map_offset: u32,
    pub maximum_size: u32,
    pub memory: *const u8,
    pub chunk: *const Chunk,
}

#[repr(C)]
pub struct Chunk {
    pub offset: u32,
    pub size: u32,
    pub stride: i32,
    pub flags: i32,
}

/// `struct pw_stream_events`, version 0.
#[repr(C)]
pub struct StreamEvents {
    pub version: u32,
    pub destroy: Option<unsafe extern "C" fn(*mut c_void)>,
    pub state_changed: Option<unsafe extern "C" fn(*mut c_void, c_int, c_int, *const c_char)>,
    pub control_info: Option<unsafe extern "C" fn(*mut c_void, u32, *const c_void)>,
    pub input_output_changed: Option<unsafe extern "C" fn(*mut c_void, u32, *mut c_void, u32)>,
    pub parameter_changed: Option<unsafe extern "C" fn(*mut c_void, u32, *const u32)>,
    pub add_buffer: Option<unsafe extern "C" fn(*mut c_void, *mut Buffer)>,
    pub remove_buffer: Option<unsafe extern "C" fn(*mut c_void, *mut Buffer)>,
    pub process: Option<unsafe extern "C" fn(*mut c_void)>,
    pub drained: Option<unsafe extern "C" fn(*mut c_void)>,
}

macro_rules! library_functions {
    ($($name:ident($($argument:ty),*) $(-> $result:ty)?;)*) => {
        #[allow(non_snake_case)]
        pub struct PipeWire {
            $(pub $name: unsafe extern "C" fn($($argument),*) $(-> $result)?,)*
            _library: Library,
        }

        impl PipeWire {
            pub fn load() -> Result<Self> {
                let missing = "the PipeWire library of this PC cannot be used, so its Wayland screen cannot be read";
                // SAFETY: the signatures below are those of the PipeWire headers.
                unsafe {
                    let library = Library::new(LIBRARY_NAME).context(missing)?;
                    $(let $name = *library.get(stringify!($name)).context(missing)?;)*
                    let pipewire = Self { $($name,)* _library: library };
                    (pipewire.pw_init)(std::ptr::null_mut(), std::ptr::null_mut());
                    Ok(pipewire)
                }
            }
        }
    };
}

library_functions! {
    pw_init(*mut c_int, *mut c_void);
    pw_thread_loop_new(*const c_char, *const Dictionary) -> *mut ThreadLoop;
    pw_thread_loop_get_loop(*mut ThreadLoop) -> *mut Loop;
    pw_thread_loop_start(*mut ThreadLoop) -> c_int;
    pw_thread_loop_stop(*mut ThreadLoop);
    pw_thread_loop_lock(*mut ThreadLoop);
    pw_thread_loop_unlock(*mut ThreadLoop);
    pw_thread_loop_destroy(*mut ThreadLoop);
    pw_context_new(*mut Loop, *mut Properties, usize) -> *mut ClientContext;
    pw_context_connect_fd(*mut ClientContext, c_int, *mut Properties, usize) -> *mut Core;
    pw_context_destroy(*mut ClientContext);
    pw_properties_new_dict(*const Dictionary) -> *mut Properties;
    pw_stream_new(*mut Core, *const c_char, *mut Properties) -> *mut Stream;
    pw_stream_add_listener(*mut Stream, *mut Hook, *const StreamEvents, *mut c_void);
    pw_stream_connect(*mut Stream, c_int, u32, c_int, *mut *const u64, u32) -> c_int;
    pw_stream_update_params(*mut Stream, *mut *const u64, u32) -> c_int;
    pw_stream_dequeue_buffer(*mut Stream) -> *mut Buffer;
    pw_stream_queue_buffer(*mut Stream, *mut Buffer) -> c_int;
    pw_stream_destroy(*mut Stream);
}
