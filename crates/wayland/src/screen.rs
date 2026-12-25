//! Receives the shared screen. The newest frame stays in its PipeWire buffer
//! and is only copied when somebody asks for it.

use std::cell::{Cell, UnsafeCell};
use std::ffi::{CStr, c_char, c_int, c_void};
use std::io::Error;
use std::os::fd::{IntoRawFd, OwnedFd};
use std::ptr::null_mut;
use std::sync::mpsc::Sender;

use anyhow::{Context, Result, ensure};

use crate::events::Event;
use crate::pipewire::*;
use crate::pod::{self, VideoFormat};
use crate::protocol::Frame;

static STREAM_EVENTS: StreamEvents = StreamEvents {
    version: 0,
    destroy: None,
    state_changed: Some(on_state_changed),
    control_info: None,
    input_output_changed: None,
    parameter_changed: Some(on_parameter_changed),
    add_buffer: Some(on_add_buffer),
    remove_buffer: Some(on_remove_buffer),
    process: Some(on_process),
    drained: None,
};

#[derive(Clone, Copy)]
struct ReceivedFrame {
    buffer: *mut Buffer,
    format: VideoFormat,
    pixels: *const u8,
    stride: usize,
}

/// The memory of a buffer, kept in its `user_data`. PipeWire could map it
/// itself, but does so without read access when the compositor forgets to mark
/// it as readable, as xdg-desktop-portal-wlr 0.7 does.
struct Mapping {
    address: *mut c_void,
    length: usize,
}

impl Mapping {
    fn new(data: &Data) -> Result<Self> {
        let length = data.map_offset as usize + data.maximum_size as usize;
        // SAFETY: a new read-only mapping of a file descriptor.
        let address = unsafe {
            libc::mmap(
                null_mut(),
                length,
                libc::PROT_READ,
                libc::MAP_SHARED,
                data.file_descriptor as c_int,
                0,
            )
        };
        if address == libc::MAP_FAILED {
            return Err(Error::last_os_error()).context("mapping a video buffer");
        }
        Ok(Self { address, length })
    }
}

impl Drop for Mapping {
    fn drop(&mut self) {
        // SAFETY: nothing reads a buffer after it was removed.
        unsafe { libc::munmap(self.address, self.length) };
    }
}

/// Everything in here is used by one thread at a time: by the PipeWire thread
/// in callbacks, by others while they hold the lock of the thread loop.
struct State {
    pipewire: PipeWire,
    stream: *mut Stream,
    events: Sender<Event>,
    format: Cell<Option<VideoFormat>>,
    newest: Cell<Option<ReceivedFrame>>,
    newest_was_taken: Cell<bool>,
    any_frame_arrived: Cell<bool>,
    hook: UnsafeCell<Hook>,
}

pub struct ScreenStream {
    state: *mut State,
    thread_loop: *mut ThreadLoop,
    context: *mut ClientContext,
}

fn check<T>(pointer: *mut T, action: &'static str) -> Result<*mut T> {
    if pointer.is_null() {
        return Err(Error::last_os_error()).context(action);
    }
    Ok(pointer)
}

fn check_code(code: c_int, action: &'static str) -> Result<()> {
    if code < 0 {
        return Err(Error::from_raw_os_error(-code)).context(action);
    }
    Ok(())
}

fn stream_properties(pipewire: &PipeWire) -> *mut Properties {
    let items = [
        (c"media.type", c"Video"),
        (c"media.category", c"Capture"),
        (c"media.role", c"Screen"),
    ]
    .map(|(key, value)| DictionaryItem {
        key: key.as_ptr(),
        value: value.as_ptr(),
    });
    let dictionary = Dictionary {
        flags: 0,
        item_count: items.len() as u32,
        items: items.as_ptr(),
    };
    // SAFETY: the library copies the dictionary.
    unsafe { (pipewire.pw_properties_new_dict)(&dictionary) }
}

impl ScreenStream {
    /// On an error the program ends, so nothing is torn down here.
    pub fn connect(pipewire: PipeWire, remote: OwnedFd, node_id: u32, events: Sender<Event>) -> Result<Self> {
        // SAFETY: the thread loop starts last, so until then this thread is the
        // only one that uses these objects.
        unsafe {
            let thread_loop = check(
                (pipewire.pw_thread_loop_new)(c"rdbg-wayland".as_ptr(), std::ptr::null()),
                "starting PipeWire",
            )?;
            let context = check(
                (pipewire.pw_context_new)((pipewire.pw_thread_loop_get_loop)(thread_loop), null_mut(), 0),
                "starting PipeWire",
            )?;
            let core = check(
                (pipewire.pw_context_connect_fd)(context, remote.into_raw_fd(), null_mut(), 0),
                "connecting to PipeWire",
            )?;
            let stream = check(
                (pipewire.pw_stream_new)(core, c"rdbg screen".as_ptr(), stream_properties(&pipewire)),
                "creating the video stream",
            )?;
            let state = Box::into_raw(Box::new(State {
                pipewire,
                stream,
                events,
                format: Cell::new(None),
                newest: Cell::new(None),
                newest_was_taken: Cell::new(false),
                any_frame_arrived: Cell::new(false),
                hook: UnsafeCell::default(),
            }));
            let pipewire = &(*state).pipewire;
            (pipewire.pw_stream_add_listener)(stream, (*state).hook.get(), &STREAM_EVENTS, state.cast());
            let formats = pod::offered_formats();
            let mut format_pointers = formats.each_ref().map(|format| format.as_ptr());
            check_code(
                (pipewire.pw_stream_connect)(
                    stream,
                    DIRECTION_INPUT,
                    node_id,
                    STREAM_AUTOCONNECT | STREAM_DO_NOT_RECONNECT,
                    format_pointers.as_mut_ptr(),
                    format_pointers.len() as u32,
                ),
                "connecting the video stream",
            )?;
            check_code((pipewire.pw_thread_loop_start)(thread_loop), "starting PipeWire")?;
            Ok(Self {
                state,
                thread_loop,
                context,
            })
        }
    }

    /// Copies the newest frame, unless there is none or it was already taken.
    pub fn take_newest_frame(&self, frame: &mut Frame) -> bool {
        // SAFETY: the lock keeps the PipeWire thread from recycling the buffer.
        unsafe {
            let state = &*self.state;
            (state.pipewire.pw_thread_loop_lock)(self.thread_loop);
            let newest = state.newest.get().filter(|_| !state.newest_was_taken.get());
            if let Some(newest) = newest {
                copy_frame(&newest, frame);
                state.newest_was_taken.set(true);
            }
            (state.pipewire.pw_thread_loop_unlock)(self.thread_loop);
            newest.is_some()
        }
    }
}

impl Drop for ScreenStream {
    fn drop(&mut self) {
        // SAFETY: no callback runs any more once the thread has stopped, except
        // those that destroying the stream causes on this thread.
        unsafe {
            let pipewire = &(*self.state).pipewire;
            (pipewire.pw_thread_loop_stop)(self.thread_loop);
            (pipewire.pw_stream_destroy)((*self.state).stream);
            (pipewire.pw_context_destroy)(self.context);
            (pipewire.pw_thread_loop_destroy)(self.thread_loop);
            drop(Box::from_raw(self.state));
        }
    }
}

unsafe fn copy_frame(source: &ReceivedFrame, frame: &mut Frame) {
    let row_length = source.format.width as usize * 4;
    let height = source.format.height as usize;
    frame.width = source.format.width;
    frame.height = source.format.height;
    frame.pixels.resize(row_length * height, 0);
    for (index, row) in frame.pixels.chunks_exact_mut(row_length).enumerate() {
        // SAFETY: `read_frame` checked that all rows lie within the buffer.
        let pixels =
            unsafe { std::slice::from_raw_parts(source.pixels.add(index * source.stride), row_length) };
        row.copy_from_slice(pixels);
        if source.format.red_first {
            for pixel in row.as_chunks_mut::<4>().0 {
                pixel.swap(0, 2);
            }
        }
    }
}

unsafe fn first_data<'a>(buffer: *mut Buffer) -> Result<&'a Data> {
    // SAFETY: PipeWire keeps the contents until the buffer is removed.
    unsafe {
        let contents = &*(*buffer).contents;
        ensure!(
            contents.data_count > 0,
            "the desktop sent a video buffer without data"
        );
        Ok(&*contents.data)
    }
}

/// Returns nothing for buffers without a picture, which compositors send when
/// only the pointer has moved or when copying the screen has failed.
unsafe fn read_frame(buffer: *mut Buffer, format: VideoFormat) -> Result<Option<ReceivedFrame>> {
    // SAFETY: a dequeued buffer and what it points to stay valid until it is
    // queued again or removed.
    let (data, chunk, mapping) = unsafe {
        let data = first_data(buffer)?;
        (data, &*data.chunk, (*buffer).user_data.cast::<Mapping>().as_ref())
    };
    if chunk.size == 0 || chunk.flags & CHUNK_CORRUPTED != 0 {
        return Ok(None);
    }
    let memory = match mapping {
        // SAFETY: the mapping starts at the beginning of the file.
        Some(mapping) => unsafe { mapping.address.cast::<u8>().add(data.map_offset as usize) },
        None => data.memory.cast_mut(),
    };
    ensure!(
        !memory.is_null(),
        "the desktop sent a video buffer that is not in shared memory"
    );
    let row_length = format.width as usize * 4;
    let stride = usize::try_from(chunk.stride)?;
    let offset = chunk.offset as usize;
    let end = offset + stride * (format.height as usize - 1) + row_length;
    ensure!(
        stride >= row_length && end <= data.maximum_size as usize,
        "the desktop sent a video buffer that does not fit {}x{} pixels",
        format.width,
        format.height
    );
    Ok(Some(ReceivedFrame {
        buffer,
        format,
        // SAFETY: the offset is within the buffer.
        pixels: unsafe { memory.add(offset) },
        stride,
    }))
}

impl State {
    unsafe fn from_callback<'a>(data: *mut c_void) -> &'a Self {
        // SAFETY: `connect` registered this pointer, and it lives as long as
        // the stream.
        unsafe { &*data.cast::<Self>() }
    }

    fn send(&self, event: Event) {
        // The receiver is only gone when the program is ending.
        let _ = self.events.send(event);
    }

    fn fail(&self, reason: String) {
        self.send(Event::Failed(reason));
    }
}

unsafe extern "C" fn on_state_changed(data: *mut c_void, _old: c_int, new: c_int, error: *const c_char) {
    let state = unsafe { State::from_callback(data) };
    match new {
        STREAM_STATE_ERROR => {
            let reason = if error.is_null() {
                "unknown reason".into()
            } else {
                unsafe { CStr::from_ptr(error) }.to_string_lossy()
            };
            state.fail(format!("the video stream of the desktop failed: {reason}"));
        }
        STREAM_STATE_UNCONNECTED => state.fail("the desktop ended the video stream".to_string()),
        _ => {}
    }
}

unsafe extern "C" fn on_parameter_changed(data: *mut c_void, parameter: u32, value: *const u32) {
    let state = unsafe { State::from_callback(data) };
    if parameter != pod::PARAM_FORMAT || value.is_null() {
        return;
    }
    // SAFETY: a pod starts with the length of its body in bytes and its type.
    let body = unsafe { std::slice::from_raw_parts(value.add(2), *value as usize / 4) };
    let Some(format) = pod::parse_format(body) else {
        state.fail("the desktop chose an unknown video format".to_string());
        return;
    };
    state.format.set(Some(format));
    let buffers = pod::wanted_buffers();
    let result = unsafe { (state.pipewire.pw_stream_update_params)(state.stream, &mut buffers.as_ptr(), 1) };
    match check_code(result, "asking for video buffers") {
        Ok(()) => state.send(Event::FormatNegotiated {
            width: format.width,
            height: format.height,
        }),
        Err(error) => state.fail(format!("{error:#}")),
    }
}

unsafe extern "C" fn on_add_buffer(data: *mut c_void, buffer: *mut Buffer) {
    let state = unsafe { State::from_callback(data) };
    let mapping = unsafe { first_data(buffer) }.and_then(|data| {
        (data.kind == DATA_MEMORY_FILE)
            .then(|| Mapping::new(data))
            .transpose()
    });
    match mapping {
        Ok(mapping) => {
            let mapping = mapping.map_or(null_mut(), |mapping| Box::into_raw(Box::new(mapping)));
            unsafe { (*buffer).user_data = mapping.cast() };
        }
        Err(error) => state.fail(format!("{error:#}")),
    }
}

unsafe extern "C" fn on_remove_buffer(data: *mut c_void, buffer: *mut Buffer) {
    let state = unsafe { State::from_callback(data) };
    if state.newest.get().is_some_and(|newest| newest.buffer == buffer) {
        state.newest.set(None);
    }
    unsafe {
        let mapping = std::mem::replace(&mut (*buffer).user_data, null_mut()).cast::<Mapping>();
        if !mapping.is_null() {
            drop(Box::from_raw(mapping));
        }
    }
}

unsafe extern "C" fn on_process(data: *mut c_void) {
    let state = unsafe { State::from_callback(data) };
    let recycle = |buffer| unsafe { (state.pipewire.pw_stream_queue_buffer)(state.stream, buffer) };
    loop {
        let buffer = unsafe { (state.pipewire.pw_stream_dequeue_buffer)(state.stream) };
        if buffer.is_null() {
            return;
        }
        let Some(format) = state.format.get() else {
            recycle(buffer);
            continue;
        };
        match unsafe { read_frame(buffer, format) } {
            Ok(Some(received)) => {
                if let Some(previous) = state.newest.replace(Some(received)) {
                    recycle(previous.buffer);
                }
                state.newest_was_taken.set(false);
                if !state.any_frame_arrived.replace(true) {
                    state.send(Event::FirstFrameArrived);
                }
            }
            Ok(None) => {
                recycle(buffer);
            }
            Err(error) => {
                recycle(buffer);
                state.fail(format!("{error:#}"));
                return;
            }
        }
    }
}
