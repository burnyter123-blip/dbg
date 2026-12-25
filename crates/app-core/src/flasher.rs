use std::ffi::c_void;

unsafe extern "C" {
    fn flasher_size() -> u32;
    fn flasher_init(flasher: *mut c_void);
    fn flasher_tick(flasher: *mut c_void, now: u32);
    fn flasher_receive(flasher: *mut c_void, data: *const u8, length: u32);
    fn flasher_send(flasher: *mut c_void, into: *mut u8, capacity: u32) -> u32;
    fn flasher_connect(flasher: *mut c_void, baud: u32);
    fn flasher_read(flasher: *mut c_void, address: u32, into: *mut u8, length: u32);
    fn flasher_add(flasher: *mut c_void, address: u32, data: *const u8, length: u32) -> bool;
    fn flasher_write(flasher: *mut c_void);
    fn flasher_erase(flasher: *mut c_void, address: u32, length: u32);
    fn flasher_restart(flasher: *mut c_void);
    fn flasher_state(flasher: *const c_void) -> i32;
    fn flasher_error(flasher: *const c_void) -> i32;
    fn flasher_detail(flasher: *const c_void) -> i32;
    fn flasher_phase(flasher: *const c_void) -> i32;
    fn flasher_done(flasher: *const c_void) -> u32;
    fn flasher_total(flasher: *const c_void) -> u32;
    fn flasher_part(flasher: *const c_void) -> u32;
    fn flasher_flash_size(flasher: *const c_void) -> u32;
    fn flasher_sha256(data: *const u8, length: u32, hash: *mut u8);
    fn flasher_fit_bootloader(image: *mut u8, length: u32, flash_bytes: u32) -> bool;
    fn flasher_find_board(table: *const u8, length: u32, offset: *mut u32, size: *mut u32) -> bool;
}

#[unsafe(no_mangle)]
pub extern "C" fn rdbg_flasher_new() -> *mut c_void {
    let words = (unsafe { flasher_size() } as usize).div_ceil(8);
    let flasher = Box::leak(vec![0u64; words].into_boxed_slice()).as_mut_ptr().cast();
    unsafe { flasher_init(flasher) };
    flasher
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_free(flasher: *mut c_void) {
    let words = (unsafe { flasher_size() } as usize).div_ceil(8);
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(flasher.cast::<u64>(), words)) });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_tick(flasher: *mut c_void, now: u32) {
    unsafe { flasher_tick(flasher, now) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_receive(flasher: *mut c_void, data: *const u8, length: u32) {
    unsafe { flasher_receive(flasher, data, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_send(flasher: *mut c_void, into: *mut u8, capacity: u32) -> u32 {
    unsafe { flasher_send(flasher, into, capacity) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_connect(flasher: *mut c_void, baud: u32) {
    unsafe { flasher_connect(flasher, baud) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_read(flasher: *mut c_void, address: u32, into: *mut u8, length: u32) {
    unsafe { flasher_read(flasher, address, into, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_add(flasher: *mut c_void, address: u32, data: *const u8, length: u32) -> bool {
    unsafe { flasher_add(flasher, address, data, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_write(flasher: *mut c_void) {
    unsafe { flasher_write(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_erase(flasher: *mut c_void, address: u32, length: u32) {
    unsafe { flasher_erase(flasher, address, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_restart(flasher: *mut c_void) {
    unsafe { flasher_restart(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_state(flasher: *const c_void) -> i32 {
    unsafe { flasher_state(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_error(flasher: *const c_void) -> i32 {
    unsafe { flasher_error(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_detail(flasher: *const c_void) -> i32 {
    unsafe { flasher_detail(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_phase(flasher: *const c_void) -> i32 {
    unsafe { flasher_phase(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_done(flasher: *const c_void) -> u32 {
    unsafe { flasher_done(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_total(flasher: *const c_void) -> u32 {
    unsafe { flasher_total(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_part(flasher: *const c_void) -> u32 {
    unsafe { flasher_part(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_flash_size(flasher: *const c_void) -> u32 {
    unsafe { flasher_flash_size(flasher) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_sha256(data: *const u8, length: u32, hash: *mut u8) {
    unsafe { flasher_sha256(data, length, hash) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_fit_bootloader(image: *mut u8, length: u32, flash_bytes: u32) -> bool {
    unsafe { flasher_fit_bootloader(image, length, flash_bytes) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_find_board(table: *const u8, length: u32, offset: *mut u32, size: *mut u32) -> bool {
    unsafe { flasher_find_board(table, length, offset, size) }
}
