#pragma once

#include "json.h"
#include "screen.h"
#include <stdint.h>

/*
 * Card setup: the web flasher fills the SD card over USB. It sends requests as
 * `u16 big endian length | JSON`, and the content of a file as raw bytes after
 * a "write" was answered. One connection is one call of setup_serve().
 */

#define SETUP_MESSAGE_MAX 1024
#define SETUP_PATH_MAX 64
#define SETUP_HASH_SIZE 32
/* In the root of the card. New content is there until it is complete. */
#define SETUP_TEMPORARY "rdbg-setup.tmp"

typedef enum {
    SETUP_CARD_NONE,
    /* There is no FAT32 file system that can be mounted. */
    SETUP_CARD_UNREADABLE,
    SETUP_CARD_READY,
} setup_card_t;

typedef struct {
    setup_card_t card;
    uint64_t size;
    uint64_t free;
} setup_card_info_t;

/* Functions that can fail return NULL on success, or the error text, which must
 * be a constant. Only one file is open at a time. */
typedef struct {
    /* Waits for some bytes. Zero if the connection has ended. */
    size_t (*receive)(uint8_t *data, size_t capacity);
    /* Waits until there is room for all. */
    void (*send)(const uint8_t *data, size_t length);
    bool (*connected)(void);
    uint32_t (*now_ms)(void);
    /* Looks for a card again unless one is ready. */
    void (*card)(setup_card_info_t *info);
    const char *(*format)(void);
    /* `found` is false, without an error, if there is no such file. */
    const char *(*open)(const char *path, bool *found, uint32_t *size);
    /* Zero bytes at the end of the file. */
    const char *(*read)(uint8_t *data, size_t capacity, size_t *length);
    /* Makes the temporary file for what becomes `path`. */
    const char *(*create)(const char *path, uint32_t size);
    const char *(*write)(const uint8_t *data, size_t length);
    /* Also reports what could not be written. */
    const char *(*close)(void);
    /* Puts the temporary file in place of `path`. */
    const char *(*commit)(const char *path);
    /* Closes and deletes the temporary file, as far as there is one. */
    void (*discard)(void);
    void (*hash_start)(void);
    void (*hash_update)(const uint8_t *data, size_t length);
    void (*hash_finish)(uint8_t hash[SETUP_HASH_SIZE]);
} setup_operations_t;

typedef struct {
    setup_operations_t operations;
    const char *firmware;
    const char *board;
    /* Empty, or why the board's configuration cannot be used. */
    const char *board_problem;
    /* For pieces of files. */
    uint8_t *buffer;
    size_t buffer_size;
    /* What the screen shows. */
    setup_status_t status;
    json_t json;
    char message[2 + SETUP_MESSAGE_MAX + 1];
} setup_t;

/* Serves one connection. True if the browser has finished the setup. */
bool setup_serve(setup_t *setup);
bool setup_path_valid(const char *path);
