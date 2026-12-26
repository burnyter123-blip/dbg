#pragma once

#include "json.h"
#include "screen.h"
#include <stdint.h>

#define SETUP_MESSAGE_MAX 1024
#define SETUP_PATH_MAX 64
#define SETUP_HASH_SIZE 32
#define SETUP_TEMPORARY "rdbg-setup.tmp"
#define SETUP_PROTOCOL 2
#define SETUP_PAGE 8

typedef enum {
    SETUP_CARD_NONE,
    SETUP_CARD_UNREADABLE,
    SETUP_CARD_READY,
} setup_card_t;

typedef struct {
    setup_card_t card;
    uint64_t size;
    uint64_t free;
} setup_card_info_t;

typedef struct {
    char name[SETUP_PATH_MAX + 1];
    uint32_t size;
    bool is_directory;
} setup_entry_t;

typedef struct {
    size_t (*receive)(uint8_t *data, size_t capacity);
    void (*send)(const uint8_t *data, size_t length);
    bool (*connected)(void);
    uint32_t (*now_ms)(void);
    void (*card)(setup_card_info_t *info);
    const char *(*format)(void);
    const char *(*open)(const char *path, bool *found, uint32_t *size);
    const char *(*read)(uint8_t *data, size_t capacity, size_t *length);
    const char *(*create)(const char *path, uint32_t size);
    const char *(*write)(const uint8_t *data, size_t length);
    const char *(*close)(void);
    const char *(*commit)(const char *path);
    void (*discard)(void);
    const char *(*list)(const char *path, uint32_t from, setup_entry_t *entries, size_t capacity, size_t *count, bool *more);
    const char *(*remove)(const char *path);
    bool (*locked)(void);
    const char *(*gate)(void);
    void (*hash_start)(void);
    void (*hash_update)(const uint8_t *data, size_t length);
    void (*hash_finish)(uint8_t hash[SETUP_HASH_SIZE]);
} setup_operations_t;

typedef struct {
    setup_operations_t operations;
    const char *firmware;
    const char *board;
    const char *board_problem;
    uint8_t *buffer;
    size_t buffer_size;
    setup_status_t status;
    json_t json;
    char message[2 + SETUP_MESSAGE_MAX + 1];
    setup_entry_t entries[SETUP_PAGE];
} setup_t;

bool setup_serve(setup_t *setup);
bool setup_path_valid(const char *path);
