#pragma once

#include <stdbool.h>
#include <stdint.h>

#if defined(__wasm__)
#define FLASHER_API __attribute__((visibility("default")))
#else
#define FLASHER_API
#endif

#define FLASHER_PARTS 8
#define FLASHER_CHIP_ESP32S3 9
#define FLASHER_HASH_LENGTH 32

enum {
    FLASHER_IDLE,
    FLASHER_BUSY,
    FLASHER_DONE,
    FLASHER_FAILED,
};

enum {
    FLASHER_OK,
    FLASHER_SILENT,
    FLASHER_REFUSED,
    FLASHER_WRONG_CHIP,
    FLASHER_LOCKED,
    FLASHER_MISMATCH,
    FLASHER_MISUSED,
};

enum {
    FLASHER_RESTING,
    FLASHER_CONNECTING,
    FLASHER_READING,
    FLASHER_ERASING,
    FLASHER_WRITING,
    FLASHER_CHECKING,
    FLASHER_RESTARTING,
};

typedef struct flasher flasher_t;

FLASHER_API uint32_t flasher_size(void);
FLASHER_API void flasher_init(flasher_t *flasher);

FLASHER_API void flasher_tick(flasher_t *flasher, uint32_t now_ms);
FLASHER_API void flasher_receive(flasher_t *flasher, const uint8_t *data, uint32_t length);
FLASHER_API uint32_t flasher_send(flasher_t *flasher, uint8_t *into, uint32_t capacity);

FLASHER_API void flasher_connect(flasher_t *flasher, uint32_t baud);
FLASHER_API void flasher_read(flasher_t *flasher, uint32_t address, uint8_t *into, uint32_t length);
FLASHER_API bool flasher_add(flasher_t *flasher, uint32_t address, const uint8_t *data, uint32_t length);
FLASHER_API void flasher_write(flasher_t *flasher);
FLASHER_API void flasher_erase(flasher_t *flasher, uint32_t address, uint32_t length);
FLASHER_API void flasher_restart(flasher_t *flasher);

FLASHER_API int flasher_state(const flasher_t *flasher);
FLASHER_API int flasher_error(const flasher_t *flasher);
FLASHER_API int flasher_detail(const flasher_t *flasher);
FLASHER_API int flasher_phase(const flasher_t *flasher);
FLASHER_API uint32_t flasher_done(const flasher_t *flasher);
FLASHER_API uint32_t flasher_total(const flasher_t *flasher);
FLASHER_API uint32_t flasher_part(const flasher_t *flasher);
FLASHER_API uint32_t flasher_baud(const flasher_t *flasher);
FLASHER_API uint32_t flasher_flash_size(const flasher_t *flasher);
FLASHER_API bool flasher_is_usb(const flasher_t *flasher);

FLASHER_API void flasher_sha256(const uint8_t *data, uint32_t length, uint8_t hash[FLASHER_HASH_LENGTH]);
FLASHER_API bool flasher_fit_bootloader(uint8_t *image, uint32_t length, uint32_t flash_bytes);
FLASHER_API bool flasher_find_board(const uint8_t *table, uint32_t length, uint32_t *offset, uint32_t *size);
