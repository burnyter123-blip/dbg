#include "screen.h"

#include "vendor/font8x8_basic.h"
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#define BLACK 0x0000
#define WHITE 0xffff
#define GREY 0x9cf3
#define GREEN 0x07e0
#define YELLOW 0xffe0
#define CYAN 0x07ff
#define RED 0xf800

#define GLYPH_WIDTH 8

__attribute__((format(printf, 4, 5)))
static void set_row(screen_row_t *row, uint16_t color, uint16_t background, const char *format, ...)
{
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(row->text, sizeof(row->text), format, arguments);
    va_end(arguments);
    row->color = color;
    row->background = background;
}

static void compose_ble(const screen_status_t *status, screen_row_t *row)
{
    if (status->forget_countdown > 0) {
        set_row(row, WHITE, RED, "Forget phones: %u s", status->forget_countdown);
    } else if (status->forgotten) {
        set_row(row, BLACK, GREEN, "All phones forgotten");
    } else if (status->ble == BLE_CONNECTED) {
        set_row(row, GREEN, BLACK, "App: %s", status->app_attached ? "in session" : "connected");
    } else if (status->ble == BLE_SECURING) {
        set_row(row, YELLOW, BLACK, "App: securing");
    } else if (status->pairing_open) {
        set_row(row, YELLOW, BLACK, "Pair: %s", status->device_name);
    } else {
        set_row(row, CYAN, BLACK, "BLE: %s", status->device_name);
    }
}

static void compose_drive(const screen_status_t *status, screen_row_t *row)
{
    if (!status->sd_present) {
        set_row(row, YELLOW, BLACK, "Drive: no SD card");
    } else if (status->volume_label_wrong) {
        set_row(row, YELLOW, BLACK, "SD label not RDBG");
    } else if (status->boot_mode) {
        set_row(row, YELLOW, BLACK, "Boot: %.14s", status->msc_image);
    } else {
        set_row(row, WHITE, BLACK, "Drive: %.13s", status->msc_image);
    }
}

static void compose_input(const screen_status_t *status, screen_row_t *row)
{
    switch (status->input) {
    case INPUT_TYPING: set_row(row, WHITE, RED, ">>>>> TYPING <<<<<"); break;
    case INPUT_KEYS: set_row(row, WHITE, RED, ">> PRESSING KEYS <<"); break;
    case INPUT_MOUSE: set_row(row, WHITE, RED, ">> MOVING MOUSE <<"); break;
    case INPUT_NONE: set_row(row, GREY, BLACK, "No input"); break;
    }
}

void screen_compose(const screen_status_t *status, screen_t *screen)
{
    memset(screen, 0, sizeof(*screen));
    set_row(&screen->rows[0], BLACK, WHITE, "%s %s  %s", status->os == OS_WINDOWS ? "WINDOWS" : "LINUX",
            status->layout == LAYOUT_DE ? "DE" : "US", status->firmware);
    set_row(&screen->rows[1], status->agent_connected ? GREEN : GREY, BLACK, "Agent: %s",
            status->agent_connected ? "connected" : "none");
    compose_ble(status, &screen->rows[2]);
    compose_drive(status, &screen->rows[3]);
    compose_input(status, &screen->rows[4]);
}

led_color_t screen_led(const screen_status_t *status)
{
    if (status->input != INPUT_NONE) {
        return (led_color_t){255, 0, 0};
    }
    if (status->ble == BLE_SECURING || (status->ble == BLE_ADVERTISING && status->pairing_open)) {
        return (led_color_t){160, 100, 0};
    }
    if (status->ble == BLE_CONNECTED) {
        return status->agent_connected ? (led_color_t){0, 160, 0} : (led_color_t){0, 0, 200};
    }
    return status->agent_connected ? (led_color_t){0, 90, 90} : (led_color_t){30, 30, 30};
}

static bool glyph_pixel(char c, int x, int y)
{
    return font8x8_basic[(unsigned char)c & 0x7f][y] >> x & 1;
}

screen_area_t screen_fit(int display_width, int display_height)
{
    int across = display_width / SCREEN_WIDTH, down = display_height / SCREEN_HEIGHT;
    int scale = across < down ? across : down;
    int width = SCREEN_WIDTH * scale, height = SCREEN_HEIGHT * scale;
    return (screen_area_t){.scale = scale,
                           .x = (display_width - width) / 2,
                           .y = (display_height - height) / 2,
                           .width = width,
                           .height = height};
}

void screen_draw_line(const screen_t *screen, int scale, int line, uint8_t *pixels)
{
    int y = line / scale;
    const screen_row_t *row = &screen->rows[y / SCREEN_ROW_HEIGHT];
    int glyph_y = y % SCREEN_ROW_HEIGHT / (SCREEN_ROW_HEIGHT / 8);
    size_t length = strlen(row->text);
    for (int x = 0; x < SCREEN_WIDTH; x++) {
        size_t column = (size_t)x / GLYPH_WIDTH;
        bool lit = column < length && glyph_pixel(row->text[column], x % GLYPH_WIDTH, glyph_y);
        uint16_t color = lit ? row->color : row->background;
        for (int i = 0; i < scale; i++) {
            *pixels++ = (uint8_t)(color >> 8);
            *pixels++ = (uint8_t)color;
        }
    }
}
