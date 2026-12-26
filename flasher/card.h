#pragma once

#include <stdbool.h>
#include <stdint.h>

#if defined(__wasm__)
#define CARD_API __attribute__((visibility("default")))
#else
#define CARD_API
#endif

#define CARD_NAME_LENGTH 64
#define CARD_ENTRIES 8
#define CARD_NO_NEXT 0xffffffffu

enum {
    CARD_IDLE,
    CARD_BUSY,
    CARD_DONE,
    CARD_FAILED,
};

enum {
    CARD_OK,
    CARD_SILENT,
    CARD_REFUSED,
    CARD_GARBLED,
    CARD_MISUSED,
};

enum {
    CARD_MISSING,
    CARD_UNREADABLE,
    CARD_READY,
};

typedef struct card card_t;

CARD_API uint32_t card_size(void);
CARD_API void card_init(card_t *card);

CARD_API void card_tick(card_t *card, uint32_t now_ms);
CARD_API void card_receive(card_t *card, const uint8_t *data, uint32_t length);
CARD_API uint32_t card_send(card_t *card, uint8_t *into, uint32_t capacity);

CARD_API void card_info(card_t *card);
CARD_API void card_list(card_t *card, const char *path, uint32_t from);
CARD_API void card_hash(card_t *card, const char *path, uint32_t size);
CARD_API void card_write(card_t *card, const char *path, uint32_t size, const char *sha256);
CARD_API uint32_t card_room(const card_t *card);
CARD_API uint32_t card_give(card_t *card, const uint8_t *data, uint32_t length);
CARD_API void card_remove(card_t *card, const char *path);
CARD_API void card_format(card_t *card);
CARD_API void card_finish(card_t *card);

CARD_API int card_state(const card_t *card);
CARD_API int card_error(const card_t *card);
CARD_API const char *card_problem(const card_t *card);
CARD_API uint32_t card_progress(const card_t *card);

CARD_API int card_kind(const card_t *card);
CARD_API uint64_t card_bytes(const card_t *card);
CARD_API uint64_t card_free_bytes(const card_t *card);
CARD_API uint32_t card_protocol(const card_t *card);
CARD_API bool card_is_locked(const card_t *card);
CARD_API const char *card_firmware(const card_t *card);
CARD_API const char *card_board(const card_t *card);
CARD_API const char *card_board_problem(const card_t *card);

CARD_API uint32_t card_entry_count(const card_t *card);
CARD_API const char *card_entry_name(const card_t *card, uint32_t index);
CARD_API uint32_t card_entry_size(const card_t *card, uint32_t index);
CARD_API bool card_entry_is_directory(const card_t *card, uint32_t index);
CARD_API uint32_t card_next(const card_t *card);

CARD_API bool card_found(const card_t *card);
CARD_API uint32_t card_file_size(const card_t *card);
CARD_API const char *card_file_hash(const card_t *card);
