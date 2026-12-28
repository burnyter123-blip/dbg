#pragma once

#include <stdint.h>

#define ASSET_FIRST_CHARACTER 32
#define ASSET_LAST_CHARACTER 126

typedef struct {
    uint8_t width, height;
    int8_t left, top;
    uint8_t advance;
    uint16_t offset;
} asset_glyph_t;

typedef struct {
    uint8_t line_height;
    asset_glyph_t glyphs[95];
} asset_font_t;

typedef struct {
    uint8_t width, height;
    uint16_t offset;
} asset_image_t;

extern const uint8_t ASSET_DATA[];
extern const asset_font_t ASSET_FONT_SMALL;
extern const asset_font_t ASSET_FONT_MEDIUM;
extern const asset_font_t ASSET_FONT_LARGE;
extern const asset_image_t ASSET_BLUETOOTH;
extern const asset_image_t ASSET_MONITOR;
extern const asset_image_t ASSET_CARD;
extern const asset_image_t ASSET_WIFI;
extern const asset_image_t ASSET_KEYBOARD;
extern const asset_image_t ASSET_MOUSE;
extern const asset_image_t ASSET_TRASH;
extern const asset_image_t ASSET_CHECK;
extern const asset_image_t ASSET_ALERT;
extern const asset_image_t ASSET_PHONE;
extern const asset_image_t ASSET_DOWNLOAD;
extern const asset_image_t ASSET_GLOBE;
extern const asset_image_t ASSET_BLUETOOTH_BIG;
extern const asset_image_t ASSET_MONITOR_BIG;
extern const asset_image_t ASSET_CARD_BIG;
extern const asset_image_t ASSET_WIFI_BIG;
extern const asset_image_t ASSET_KEYBOARD_BIG;
extern const asset_image_t ASSET_MOUSE_BIG;
extern const asset_image_t ASSET_TRASH_BIG;
extern const asset_image_t ASSET_CHECK_BIG;
extern const asset_image_t ASSET_ALERT_BIG;
extern const asset_image_t ASSET_PHONE_BIG;
extern const asset_image_t ASSET_DOWNLOAD_BIG;
extern const asset_image_t ASSET_GLOBE_BIG;
extern const asset_image_t ASSET_MARK;
extern const asset_image_t ASSET_MARK_BIG;
