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
#define BLUE 0x001f

#define GLYPH_WIDTH 8
#define PASSKEY_SCALE_X 3
#define PASSKEY_SCALE_Y 5
#define PASSKEY_TOP (SCREEN_ROW_HEIGHT + 4)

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

static void compose_pairing(const screen_status_t *status, screen_t *screen)
{
    set_row(&screen->rows[0], WHITE, BLUE, "PAIRING %s", status->device_name);
    snprintf(screen->passkey, sizeof(screen->passkey), "%06u", (unsigned)(status->passkey % 1000000));
    set_row(&screen->rows[4], GREY, BLACK, "Enter it in the app");
}

static void compose_ble(const screen_status_t *status, screen_row_t *row)
{
    if (status->ble == BLE_CONNECTED) {
        set_row(row, GREEN, BLACK, "App: %s", status->app_attached ? "in session" : "connected");
    } else if (status->ble == BLE_SECURING) {
        set_row(row, YELLOW, BLACK, "App: securing");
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
    if (status->ble == BLE_PAIRING) {
        compose_pairing(status, screen);
        return;
    }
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
    if (status->ble == BLE_PAIRING || status->ble == BLE_SECURING) {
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

static bool row_pixel(const screen_row_t *row, size_t length, int x, int y)
{
    size_t column = (size_t)x / GLYPH_WIDTH;
    return column < length && glyph_pixel(row->text[column], x % GLYPH_WIDTH, y / (SCREEN_ROW_HEIGHT / 8));
}

static bool passkey_pixel(const char *passkey, int x, int y)
{
    int digit_width = GLYPH_WIDTH * PASSKEY_SCALE_X;
    x -= (SCREEN_WIDTH - 6 * digit_width) / 2;
    y -= PASSKEY_TOP;
    if (x < 0 || x >= 6 * digit_width || y < 0 || y >= 8 * PASSKEY_SCALE_Y) {
        return false;
    }
    return glyph_pixel(passkey[x / digit_width], x % digit_width / PASSKEY_SCALE_X, y / PASSKEY_SCALE_Y);
}

void screen_draw_row(const screen_t *screen, int row, uint8_t pixels[SCREEN_WIDTH * SCREEN_ROW_HEIGHT * 2])
{
    const screen_row_t *content = &screen->rows[row];
    size_t length = strlen(content->text);
    bool passkey = screen->passkey[0] != '\0';
    for (int y = 0; y < SCREEN_ROW_HEIGHT; y++) {
        for (int x = 0; x < SCREEN_WIDTH; x++) {
            uint16_t color = row_pixel(content, length, x, y) ? content->color : content->background;
            if (passkey && passkey_pixel(screen->passkey, x, row * SCREEN_ROW_HEIGHT + y)) {
                color = WHITE;
            }
            *pixels++ = (uint8_t)(color >> 8);
            *pixels++ = (uint8_t)color;
        }
    }
}
