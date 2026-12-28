#pragma once

#include <stdint.h>

#define ASSET_FIRST_CHARACTER 32
#define ASSET_LAST_CHARACTER 126

typedef struct __attribute__((packed)) {
    uint8_t width, height;
    int8_t left, top;
    uint8_t advance;
    uint16_t offset;
} asset_glyph_t;

typedef struct __attribute__((packed)) {
    uint8_t line_height;
    asset_glyph_t glyphs[ASSET_LAST_CHARACTER - ASSET_FIRST_CHARACTER + 1];
} asset_font_t;

typedef struct __attribute__((packed)) {
    uint8_t width, height;
    uint16_t offset;
} asset_image_t;

typedef struct __attribute__((packed)) {
    asset_font_t small, medium, large;
    asset_image_t bluetooth, monitor, card, wifi, mark;
    asset_image_t keyboard_big, mouse_big, trash_big, check_big, alert_big, card_big, mark_big;
    uint8_t levels[];
} assets_t;

extern const assets_t ASSETS __asm__("_binary_screen_assets_bin_start");
