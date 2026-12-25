use crate::{Channel, Core, Outgoing};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::runtime::Runtime;

pub type Callback = extern "C" fn(kind: u32, id: u64, bytes: *mut u8, length: usize);

pub const KIND_WRITE_CONTROL: u32 = 1;
pub const KIND_WRITE_DATA: u32 = 2;
pub const KIND_START_DATA: u32 = 3;
pub const KIND_EVENT: u32 = 4;
pub const KIND_REPLY: u32 = 5;
pub const KIND_PICTURE: u32 = 11;

pub struct Handle {
    runtime: Runtime,
    core: Arc<Core>,
    callback: Callback,
    requests: Arc<Mutex<HashMap<u64, tokio::task::AbortHandle>>>,
}

fn give(callback: Callback, kind: u32, id: u64, bytes: Vec<u8>) {
    let bytes = Box::leak(bytes.into_boxed_slice());
    callback(kind, id, bytes.as_mut_ptr(), bytes.len());
}

fn runtime() -> Runtime {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("tokio runtime")
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_free(bytes: *mut u8, length: usize) {
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(bytes, length)) });
}

unsafe fn copy(bytes: *const u8, length: usize) -> Vec<u8> {
    if length == 0 {
        return Vec::new();
    }
    unsafe { std::slice::from_raw_parts(bytes, length) }.to_vec()
}

#[unsafe(no_mangle)]
pub extern "C" fn rdbg_core_new(callback: Callback) -> *mut Handle {
    let runtime = runtime();
    let entered = runtime.enter();
    let core = Core::new(Arc::new(move |outgoing| match outgoing {
        Outgoing::Write { channel, id, bytes } => {
            let kind = match channel {
                Channel::Control => KIND_WRITE_CONTROL,
                Channel::Data => KIND_WRITE_DATA,
            };
            give(callback, kind, id, bytes);
        }
        Outgoing::StartData => give(callback, KIND_START_DATA, 0, Vec::new()),
        Outgoing::Picture { width, height, rgba } => {
            give(callback, KIND_PICTURE, u64::from(width) << 32 | u64::from(height), rgba);
        }
        Outgoing::Event(event) => give(callback, KIND_EVENT, 0, event.to_string().into_bytes()),
    }));
    drop(entered);
    Box::into_raw(Box::new(Handle {
        runtime,
        core,
        callback,
        requests: Arc::default(),
    }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_core_free(handle: *mut Handle) {
    let handle = unsafe { Box::from_raw(handle) };
    handle.runtime.shutdown_timeout(Duration::from_secs(2));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_link_up(handle: *const Handle, payload: usize) {
    let handle = unsafe { &*handle };
    let _entered = handle.runtime.enter();
    handle.core.link_up(payload);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_link_down(handle: *const Handle) {
    unsafe { &*handle }.core.link_down();
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_data_started(handle: *const Handle) {
    unsafe { &*handle }.core.data_started();
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_written(handle: *const Handle, id: u64, success: bool) {
    unsafe { &*handle }.core.written(id, success);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_received(
    handle: *const Handle,
    data: bool,
    bytes: *const u8,
    length: usize,
) {
    let bytes = unsafe { copy(bytes, length) };
    let channel = if data { Channel::Data } else { Channel::Control };
    let handle = unsafe { &*handle };
    let _entered = handle.runtime.enter();
    handle.core.received(channel, &bytes);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_request(
    handle: *const Handle,
    id: u64,
    json: *const u8,
    length: usize,
) {
    let handle = unsafe { &*handle };
    let bytes = unsafe { copy(json, length) };
    let (core, callback, requests) = (handle.core.clone(), handle.callback, handle.requests.clone());
    let mut running = handle.requests.lock().unwrap();
    let task = handle.runtime.spawn(async move {
        let result = match serde_json::from_slice::<Value>(&bytes) {
            Ok(request) => {
                let method = request["method"].as_str().unwrap_or("");
                core.request(method, request["params"].clone()).await
            }
            Err(e) => Err(format!("bad request: {e}")),
        };
        if requests.lock().unwrap().remove(&id).is_some() {
            reply(callback, id, result);
        }
    });
    running.insert(id, task.abort_handle());
}

fn reply(callback: Callback, id: u64, result: Result<Value, String>) {
    let reply = match result {
        Ok(value) => json!({"ok": value}),
        Err(error) => json!({"error": error}),
    };
    give(callback, KIND_REPLY, id, reply.to_string().into_bytes());
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_cancel(handle: *const Handle, id: u64) {
    let handle = unsafe { &*handle };
    let task = handle.requests.lock().unwrap().remove(&id);
    if let Some(task) = task {
        task.abort();
        reply(handle.callback, id, Err("Stopped by the operator.".to_string()));
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_tools(_handle: *const Handle, length: *mut usize) -> *mut u8 {
    let tools = json!({
        "tools": crate::tools::definitions(),
        "instructions": crate::tools::INSTRUCTIONS,
    });
    let bytes = Box::leak(tools.to_string().into_bytes().into_boxed_slice());
    unsafe { *length = bytes.len() };
    bytes.as_mut_ptr()
}

#[cfg(feature = "simulator")]
mod simulated {
    use super::*;
    use crate::simulator::{FromDevice, Options, Simulator};

    pub const KIND_SIMULATED_CONTROL: u32 = 6;
    pub const KIND_SIMULATED_DATA: u32 = 7;
    pub const KIND_SIMULATED_WRITTEN: u32 = 8;
    pub const KIND_SIMULATED_LOG: u32 = 9;
    pub const KIND_SIMULATED_CLOSED: u32 = 10;

    pub struct SimulatorHandle {
        runtime: Runtime,
        device: Arc<Simulator>,
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn rdbg_simulator_new(
        callback: Callback,
        payload: usize,
        bytes_per_second: u32,
    ) -> *mut SimulatorHandle {
        let runtime = runtime();
        let entered = runtime.enter();
        let options = Options {
            payload,
            bytes_per_second: (bytes_per_second > 0).then_some(bytes_per_second),
            sd_card: true,
        };
        let device = Simulator::new(
            Arc::new(move |from_device| match from_device {
                FromDevice::Notify { channel: Channel::Control, bytes } => {
                    give(callback, KIND_SIMULATED_CONTROL, 0, bytes);
                }
                FromDevice::Notify { channel: Channel::Data, bytes } => {
                    give(callback, KIND_SIMULATED_DATA, 0, bytes);
                }
                FromDevice::Written(id) => give(callback, KIND_SIMULATED_WRITTEN, id, Vec::new()),
                FromDevice::Closed => give(callback, KIND_SIMULATED_CLOSED, 0, Vec::new()),
                FromDevice::Log(line) => give(callback, KIND_SIMULATED_LOG, 0, line.into_bytes()),
                FromDevice::Typed(text) => {
                    let line = format!("typed {} characters", text.chars().count());
                    give(callback, KIND_SIMULATED_LOG, 0, line.into_bytes());
                }
            }),
            options,
        );
        drop(entered);
        Box::into_raw(Box::new(SimulatorHandle { runtime, device }))
    }

    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn rdbg_simulator_free(handle: *mut SimulatorHandle) {
        let handle = unsafe { Box::from_raw(handle) };
        handle.runtime.shutdown_timeout(Duration::from_secs(2));
    }

    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn rdbg_simulator_subscribe_data(
        handle: *const SimulatorHandle,
        subscribe: bool,
    ) {
        unsafe { &*handle }.device.subscribe_data(subscribe);
    }

    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn rdbg_simulator_write(
        handle: *const SimulatorHandle,
        data: bool,
        id: u64,
        bytes: *const u8,
        length: usize,
    ) {
        let channel = if data { Channel::Data } else { Channel::Control };
        let bytes = unsafe { copy(bytes, length) };
        unsafe { &*handle }.device.write(channel, id, bytes);
    }
}
