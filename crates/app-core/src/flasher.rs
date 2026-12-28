use std::ffi::{c_char, c_void};

macro_rules! export_from_c {
    ($($name:ident($($argument:ident: $kind:ty),*) $(-> $result:ty)?;)*) => {
        unsafe extern "C" {
            $(fn $name($($argument: $kind),*) $(-> $result)?;)*
        }

        mod exported {
            use super::*;

            $(#[unsafe(export_name = concat!("rdbg_", stringify!($name)))]
            unsafe extern "C" fn $name($($argument: $kind),*) $(-> $result)? {
                unsafe { super::$name($($argument),*) }
            })*
        }
    };
}

export_from_c! {
    flasher_tick(flasher: *mut c_void, now: u32);
    flasher_receive(flasher: *mut c_void, data: *const u8, length: u32);
    flasher_send(flasher: *mut c_void, into: *mut u8, capacity: u32) -> u32;
    flasher_connect(flasher: *mut c_void, baud: u32);
    flasher_read(flasher: *mut c_void, address: u32, into: *mut u8, length: u32);
    flasher_add(flasher: *mut c_void, address: u32, data: *const u8, length: u32) -> bool;
    flasher_write(flasher: *mut c_void);
    flasher_restart(flasher: *mut c_void);
    flasher_state(flasher: *const c_void) -> i32;
    flasher_error(flasher: *const c_void) -> i32;
    flasher_detail(flasher: *const c_void) -> i32;
    flasher_phase(flasher: *const c_void) -> i32;
    flasher_done(flasher: *const c_void) -> u32;
    flasher_total(flasher: *const c_void) -> u32;
    flasher_part(flasher: *const c_void) -> u32;
    flasher_flash_size(flasher: *const c_void) -> u32;
    flasher_fit_bootloader(image: *mut u8, length: u32, flash_bytes: u32) -> bool;
    flasher_find_board(table: *const u8, length: u32, offset: *mut u32, size: *mut u32) -> bool;

    card_tick(card: *mut c_void, now: u32);
    card_receive(card: *mut c_void, data: *const u8, length: u32);
    card_send(card: *mut c_void, into: *mut u8, capacity: u32) -> u32;
    card_info(card: *mut c_void);
    card_list(card: *mut c_void, path: *const c_char, from: u32);
    card_hash(card: *mut c_void, path: *const c_char, size: u32);
    card_write(card: *mut c_void, path: *const c_char, size: u32, sha256: *const c_char);
    card_room(card: *const c_void) -> u32;
    card_give(card: *mut c_void, data: *const u8, length: u32) -> u32;
    card_remove(card: *mut c_void, path: *const c_char);
    card_format(card: *mut c_void);
    card_finish(card: *mut c_void);
    card_state(card: *const c_void) -> i32;
    card_error(card: *const c_void) -> i32;
    card_problem(card: *const c_void) -> *const c_char;
    card_progress(card: *const c_void) -> u32;
    card_kind(card: *const c_void) -> i32;
    card_bytes(card: *const c_void) -> u64;
    card_free_bytes(card: *const c_void) -> u64;
    card_protocol(card: *const c_void) -> u32;
    card_is_locked(card: *const c_void) -> bool;
    card_firmware(card: *const c_void) -> *const c_char;
    card_board(card: *const c_void) -> *const c_char;
    card_board_problem(card: *const c_void) -> *const c_char;
    card_entry_count(card: *const c_void) -> u32;
    card_entry_name(card: *const c_void, index: u32) -> *const c_char;
    card_entry_size(card: *const c_void, index: u32) -> u32;
    card_entry_is_directory(card: *const c_void, index: u32) -> bool;
    card_next(card: *const c_void) -> u32;
    card_found(card: *const c_void) -> bool;
    card_file_size(card: *const c_void) -> u32;
    card_file_hash(card: *const c_void) -> *const c_char;
}

unsafe extern "C" {
    fn flasher_size() -> u32;
    fn flasher_init(flasher: *mut c_void);
    fn card_size() -> u32;
    fn card_init(card: *mut c_void);
}

fn new(size: u32) -> *mut c_void {
    Box::leak(vec![0u64; size.div_ceil(8) as usize].into_boxed_slice()).as_mut_ptr().cast()
}

unsafe fn free(memory: *mut c_void, size: u32) {
    let words = std::ptr::slice_from_raw_parts_mut(memory.cast::<u64>(), size.div_ceil(8) as usize);
    drop(unsafe { Box::from_raw(words) });
}

#[unsafe(no_mangle)]
pub extern "C" fn rdbg_flasher_new() -> *mut c_void {
    let flasher = new(unsafe { flasher_size() });
    unsafe { flasher_init(flasher) };
    flasher
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_flasher_free(flasher: *mut c_void) {
    unsafe { free(flasher, flasher_size()) };
}

#[unsafe(no_mangle)]
pub extern "C" fn rdbg_card_new() -> *mut c_void {
    let card = new(unsafe { card_size() });
    unsafe { card_init(card) };
    card
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_card_free(card: *mut c_void) {
    unsafe { free(card, card_size()) };
}
