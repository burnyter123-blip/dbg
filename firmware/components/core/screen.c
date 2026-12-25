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

static void compose_agent(const screen_status_t *status, screen_row_t *row)
{
    if (!status->network_enabled) {
        set_row(row, status->agent_connected ? GREEN : GREY, BLACK, "Agent: %s",
                status->agent_connected ? "connected" : "none");
    } else if (strcmp(status->network_state, "online") == 0) {
        set_row(row, GREEN, BLACK, "Net: %.15s", status->network_name);
    } else if (strcmp(status->network_state, "joining") == 0) {
        set_row(row, YELLOW, BLACK, "Net: joining");
    } else if (strcmp(status->network_state, "failed") == 0) {
        set_row(row, YELLOW, BLACK, "Net: failed");
    } else {
        set_row(row, YELLOW, BLACK, "Net: no Wi-Fi");
    }
}

static void compose_drive(const screen_status_t *status, screen_row_t *row)
{
    if (!status->sd_present) {
        set_row(row, YELLOW, BLACK, "Drive: no SD card");
    } else if (status->boot_mode) {
        set_row(row, YELLOW, BLACK, "Boot: %.14s", status->msc_image);
    } else if (status->agents_missing) {
        set_row(row, YELLOW, BLACK, "SD has no agents");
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
    compose_agent(status, &screen->rows[1]);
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

static void set_text(screen_row_t *rows, int count, uint16_t color, const char *text)
{
    for (int i = 0; i < count && *text != '\0'; i++) {
        size_t length = strlen(text);
        if (length > SCREEN_COLUMNS) {
            length = SCREEN_COLUMNS;
            while (length > 0 && text[length] != ' ') {
                length--;
            }
            if (length == 0) {
                length = SCREEN_COLUMNS;
            }
        }
        set_row(&rows[i], color, BLACK, "%.*s", (int)length, text);
        text += length;
        text += *text == ' ';
    }
}

void screen_compose_setup(const setup_status_t *status, const char *firmware, screen_t *screen)
{
    static const char *const FILE_STEPS[] = {
        [SETUP_COMPARING] = "Comparing",
        [SETUP_WRITING] = "Writing",
        [SETUP_CHECKING] = "Checking",
    };
    memset(screen, 0, sizeof(*screen));
    screen_row_t *rows = screen->rows;
    set_row(&rows[0], BLACK, WHITE, "CARD SETUP  %s", firmware);
    switch (status->step) {
    case SETUP_WAITING:
        set_row(&rows[1], YELLOW, BLACK, "Waiting for browser");
        set_text(&rows[2], 3, GREY, "Choose this device on the website");
        break;
    case SETUP_CONNECTED:
        set_row(&rows[1], GREEN, BLACK, "Browser: connected");
        break;
    case SETUP_FORMATTING:
        set_row(&rows[1], WHITE, RED, "Formatting card");
        set_row(&rows[2], WHITE, BLACK, "Do not unplug");
        break;
    case SETUP_COMPARING:
    case SETUP_WRITING:
    case SETUP_CHECKING: {
        uint32_t total = status->bytes_total > 0 ? status->bytes_total : 1;
        set_row(&rows[1], CYAN, BLACK, "%s", FILE_STEPS[status->step]);
        set_row(&rows[2], WHITE, BLACK, "%s", status->file);
        set_row(&rows[3], WHITE, BLACK, "%u %%", (unsigned)((uint64_t)status->bytes_done * 100 / total));
        set_row(&rows[4], GREY, BLACK, "Do not unplug");
        break;
    }
    case SETUP_PROBLEM:
        set_row(&rows[1], WHITE, RED, "Problem");
        set_text(&rows[2], 3, YELLOW, status->problem);
        break;
    case SETUP_DONE:
        set_row(&rows[1], GREEN, BLACK, "Card is ready");
        set_row(&rows[2], WHITE, BLACK, "Restarting");
        break;
    }
}

led_color_t screen_setup_led(const setup_status_t *status)
{
    switch (status->step) {
    case SETUP_WAITING: return (led_color_t){160, 100, 0};
    case SETUP_PROBLEM: return (led_color_t){255, 0, 0};
    case SETUP_DONE: return (led_color_t){0, 160, 0};
    default: return (led_color_t){0, 0, 200};
    }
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
