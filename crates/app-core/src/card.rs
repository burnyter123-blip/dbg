use std::ffi::{c_char, c_void};

unsafe extern "C" {
    fn card_size() -> u32;
    fn card_init(card: *mut c_void);
    fn card_tick(card: *mut c_void, now: u32);
    fn card_receive(card: *mut c_void, data: *const u8, length: u32);
    fn card_send(card: *mut c_void, into: *mut u8, capacity: u32) -> u32;
    fn card_info(card: *mut c_void);
    fn card_list(card: *mut c_void, path: *const c_char, from: u32);
    fn card_hash(card: *mut c_void, path: *const c_char, size: u32);
    fn card_write(card: *mut c_void, path: *const c_char, size: u32, sha256: *const c_char);
    fn card_room(card: *const c_void) -> u32;
    fn card_give(card: *mut c_void, data: *const u8, length: u32) -> u32;
    fn card_remove(card: *mut c_void, path: *const c_char);
    fn card_format(card: *mut c_void);
    fn card_finish(card: *mut c_void);
    fn card_state(card: *const c_void) -> i32;
    fn card_error(card: *const c_void) -> i32;
    fn card_problem(card: *const c_void) -> *const c_char;
    fn card_progress(card: *const c_void) -> u32;
    fn card_kind(card: *const c_void) -> i32;
    fn card_bytes(card: *const c_void) -> u64;
    fn card_free_bytes(card: *const c_void) -> u64;
    fn card_protocol(card: *const c_void) -> u32;
    fn card_is_locked(card: *const c_void) -> bool;
    fn card_firmware(card: *const c_void) -> *const c_char;
    fn card_board(card: *const c_void) -> *const c_char;
    fn card_board_problem(card: *const c_void) -> *const c_char;
    fn card_entry_count(card: *const c_void) -> u32;
    fn card_entry_name(card: *const c_void, index: u32) -> *const c_char;
    fn card_entry_size(card: *const c_void, index: u32) -> u32;
    fn card_entry_is_directory(card: *const c_void, index: u32) -> bool;
    fn card_next(card: *const c_void) -> u32;
    fn card_found(card: *const c_void) -> bool;
    fn card_file_size(card: *const c_void) -> u32;
    fn card_file_hash(card: *const c_void) -> *const c_char;
}

#[unsafe(no_mangle)]
pub extern "C" fn rdbg_card_new() -> *mut c_void {
    let words = (unsafe { card_size() } as usize).div_ceil(8);
    let card = Box::leak(vec![0u64; words].into_boxed_slice()).as_mut_ptr().cast();
    unsafe { card_init(card) };
    card
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_free(card: *mut c_void) {
    let words = (unsafe { card_size() } as usize).div_ceil(8);
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(card.cast::<u64>(), words)) });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_tick(card: *mut c_void, now: u32) {
    unsafe { card_tick(card, now) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_receive(card: *mut c_void, data: *const u8, length: u32) {
    unsafe { card_receive(card, data, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_send(card: *mut c_void, into: *mut u8, capacity: u32) -> u32 {
    unsafe { card_send(card, into, capacity) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_info(card: *mut c_void) {
    unsafe { card_info(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_list(card: *mut c_void, path: *const c_char, from: u32) {
    unsafe { card_list(card, path, from) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_hash(card: *mut c_void, path: *const c_char, size: u32) {
    unsafe { card_hash(card, path, size) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_write(card: *mut c_void, path: *const c_char, size: u32, sha256: *const c_char) {
    unsafe { card_write(card, path, size, sha256) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_room(card: *const c_void) -> u32 {
    unsafe { card_room(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_give(card: *mut c_void, data: *const u8, length: u32) -> u32 {
    unsafe { card_give(card, data, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_remove(card: *mut c_void, path: *const c_char) {
    unsafe { card_remove(card, path) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_format(card: *mut c_void) {
    unsafe { card_format(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_finish(card: *mut c_void) {
    unsafe { card_finish(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_state(card: *const c_void) -> i32 {
    unsafe { card_state(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_error(card: *const c_void) -> i32 {
    unsafe { card_error(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_problem(card: *const c_void) -> *const c_char {
    unsafe { card_problem(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_progress(card: *const c_void) -> u32 {
    unsafe { card_progress(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_kind(card: *const c_void) -> i32 {
    unsafe { card_kind(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_bytes(card: *const c_void) -> u64 {
    unsafe { card_bytes(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_free_bytes(card: *const c_void) -> u64 {
    unsafe { card_free_bytes(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_protocol(card: *const c_void) -> u32 {
    unsafe { card_protocol(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_firmware(card: *const c_void) -> *const c_char {
    unsafe { card_firmware(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_board(card: *const c_void) -> *const c_char {
    unsafe { card_board(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_board_problem(card: *const c_void) -> *const c_char {
    unsafe { card_board_problem(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_entry_count(card: *const c_void) -> u32 {
    unsafe { card_entry_count(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_entry_name(card: *const c_void, index: u32) -> *const c_char {
    unsafe { card_entry_name(card, index) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_entry_size(card: *const c_void, index: u32) -> u32 {
    unsafe { card_entry_size(card, index) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_entry_is_directory(card: *const c_void, index: u32) -> bool {
    unsafe { card_entry_is_directory(card, index) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_next(card: *const c_void) -> u32 {
    unsafe { card_next(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_found(card: *const c_void) -> bool {
    unsafe { card_found(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_file_size(card: *const c_void) -> u32 {
    unsafe { card_file_size(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_file_hash(card: *const c_void) -> *const c_char {
    unsafe { card_file_hash(card) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_is_locked(card: *const c_void) -> bool {
    unsafe { card_is_locked(card) }
}
