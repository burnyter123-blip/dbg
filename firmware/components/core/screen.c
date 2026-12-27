#include "screen.h"

#include "screen_assets.h"
#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#define BLACK 0x0000
#define WHITE 0xffff
#define GREY 0x9cf3
#define DIM 0x632c
#define TRACK 0x2965
#define YELLOW 0xfe25
#define RED 0xd9e8
#define GREEN 0x2dee

#define OPAQUE 15

#define MARGIN 5
#define BAR_TOP 3
#define NAME_LEFT 25
#define HEADLINE_TOP 21
#define DETAIL_TOP 44
#define SLOT_TOP 62
#define SLOT_WIDTH (SCREEN_WIDTH / SCREEN_SLOTS)
#define PILL_WIDTH 30
#define PILL_HEIGHT 16
#define PROGRESS_TOP 67
#define PROGRESS_HEIGHT 6
#define ALERT_SIGN_LEFT 9
#define ALERT_TEXT_LEFT 48
#define ALERT_HEADLINE_TOP 12
#define ALERT_DETAIL_TOP 37
#define ALERT_PLAIN_LEFT 8
#define SPLASH_MARK_LEFT 30
#define SPLASH_TEXT_LEFT 74
#define DETAIL_LINES 3

__attribute__((format(printf, 3, 4)))
static void set_text(char *text, size_t size, const char *format, ...)
{
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(text, size, format, arguments);
    va_end(arguments);
}

#define SET(field, ...) set_text(field, sizeof(field), __VA_ARGS__)

static void say(screen_t *screen, screen_tone_t tone, const char *headline)
{
    screen->tone = tone;
    SET(screen->headline, "%s", headline);
}

static void alert(screen_t *screen, screen_tone_t tone, screen_sign_t sign, const char *headline)
{
    screen->view = VIEW_ALERT;
    screen->sign = sign;
    say(screen, tone, headline);
}

static bool network_is(const screen_status_t *status, const char *state)
{
    return status->network_enabled && strcmp(status->network_state, state) == 0;
}

static bool compose_takeover(const screen_status_t *status, screen_t *screen)
{
    static const char CONTROLS[] = "The app controls this PC";
    if (status->forget_countdown > 0) {
        alert(screen, TONE_BAD, SIGN_TRASH, "Forgetting");
        SET(screen->detail, "all phones in %u s. Let go to keep them.", status->forget_countdown);
    } else if (status->forgotten) {
        alert(screen, TONE_GOOD, SIGN_CHECK, "Forgotten");
        SET(screen->detail, "Every phone has to pair again.");
    } else if (status->input == INPUT_TYPING) {
        alert(screen, TONE_BAD, SIGN_KEYBOARD, "Typing");
        SET(screen->detail, "%s", CONTROLS);
    } else if (status->input == INPUT_KEYS) {
        alert(screen, TONE_BAD, SIGN_KEYBOARD, "Keys");
        SET(screen->detail, "%s", CONTROLS);
    } else if (status->input == INPUT_MOUSE) {
        alert(screen, TONE_BAD, SIGN_MOUSE, "Mouse");
        SET(screen->detail, "%s", CONTROLS);
    } else {
        return false;
    }
    return true;
}

static void compose_detail(const screen_status_t *status, screen_t *screen)
{
    if (!status->sd_present) {
        screen->tone = TONE_WARN;
        SET(screen->detail, "No SD card");
    } else if (status->boot_mode) {
        screen->tone = TONE_WARN;
        SET(screen->detail, status->boot_is_disc ? "DVD drive: %s" : "PC can start from %s", status->msc_image);
    } else if (status->agents_missing) {
        screen->tone = TONE_WARN;
        SET(screen->detail, "SD card has no agents");
    } else if (network_is(status, "online")) {
        SET(screen->detail, "Wi-Fi %s", status->network_name);
    } else if (network_is(status, "joining")) {
        SET(screen->detail, "Joining the Wi-Fi");
    } else if (network_is(status, "failed")) {
        screen->tone = TONE_WARN;
        SET(screen->detail, "Wi-Fi failed");
    } else if (status->network_enabled) {
        screen->tone = TONE_WARN;
        SET(screen->detail, "No Wi-Fi chosen");
    } else if (status->agent_connected) {
        SET(screen->detail, "Agent runs on the PC");
    } else if (status->ble == BLE_CONNECTED) {
        SET(screen->detail, "No agent on the PC");
    } else if (status->ble == BLE_SECURING) {
        SET(screen->detail, "Securing the link");
    } else if (status->pairing_open) {
        SET(screen->detail, "Choose it in the app");
    } else {
        SET(screen->detail, "Open the app to connect");
    }
}

static void compose_slots(const screen_status_t *status, screen_t *screen)
{
    bool is_linking = status->ble == BLE_SECURING || (status->ble == BLE_ADVERTISING && status->pairing_open);
    bool is_card_odd = !status->sd_present || status->boot_mode || status->agents_missing;
    screen->slots[0] = (screen_slot_t){SIGN_BLUETOOTH,
                                       status->ble == BLE_CONNECTED ? LAMP_ON : is_linking ? LAMP_WARN : LAMP_OFF};
    screen->slots[1] = (screen_slot_t){SIGN_MONITOR, status->agent_connected ? LAMP_ON : LAMP_OFF};
    screen->slots[2] = (screen_slot_t){SIGN_CARD, is_card_odd ? LAMP_WARN : LAMP_ON};
    screen->slots[3] = (screen_slot_t){SIGN_WIFI, !status->network_enabled      ? LAMP_OFF
                                                  : network_is(status, "online") ? LAMP_ON
                                                                                 : LAMP_WARN};
}

void screen_compose(const screen_status_t *status, screen_t *screen)
{
    memset(screen, 0, sizeof(*screen));
    screen->percent = SCREEN_NO_PROGRESS;
    if (compose_takeover(status, screen)) {
        return;
    }
    screen->view = VIEW_STATUS;
    SET(screen->name, "%s", status->device_name);
    screen->shows_windows = status->os == OS_WINDOWS;
    SET(screen->corner, "%s%s", status->os == OS_WINDOWS ? "" : "Linux ", status->layout);
    for (char *letter = screen->corner + strlen(screen->corner) - strlen(status->layout); *letter != '\0'; letter++) {
        *letter = (char)toupper((unsigned char)*letter);
    }
    if (status->ble == BLE_CONNECTED) {
        say(screen, TONE_PLAIN, status->app_attached ? "In session" : "Connected");
    } else if (status->ble == BLE_SECURING) {
        say(screen, TONE_PLAIN, "Connecting");
    } else if (status->pairing_open) {
        say(screen, TONE_PLAIN, "Pairing");
    } else {
        say(screen, TONE_PLAIN, "Ready");
    }
    compose_detail(status, screen);
    compose_slots(status, screen);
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

void screen_compose_setup(const setup_status_t *status, const char *firmware, screen_t *screen)
{
    static const char *const FILE_STEPS[] = {
        [SETUP_COMPARING] = "Comparing",
        [SETUP_WRITING] = "Writing",
        [SETUP_CHECKING] = "Checking",
    };
    static const char STAY[] = "Do not unplug";
    memset(screen, 0, sizeof(*screen));
    screen->view = VIEW_PROGRESS;
    screen->percent = SCREEN_NO_PROGRESS;
    SET(screen->name, "SD card");
    SET(screen->corner, "%s", firmware);
    switch (status->step) {
    case SETUP_WAITING:
    case SETUP_CONNECTED:
        say(screen, TONE_PLAIN, "SD card open");
        SET(screen->detail, "The PC does not see the drive meanwhile");
        break;
    case SETUP_FORMATTING:
        say(screen, TONE_WARN, "Formatting");
        SET(screen->detail, "%s", STAY);
        break;
    case SETUP_COMPARING:
    case SETUP_WRITING:
    case SETUP_CHECKING: {
        uint32_t total = status->bytes_total > 0 ? status->bytes_total : 1;
        say(screen, TONE_PLAIN, FILE_STEPS[status->step]);
        SET(screen->detail, "%s", status->file);
        screen->percent = (uint8_t)((uint64_t)status->bytes_done * 100 / total);
        break;
    }
    case SETUP_PROBLEM:
        alert(screen, TONE_BAD, SIGN_NONE, "Problem");
        SET(screen->detail, "%s", status->problem);
        break;
    case SETUP_DONE:
        alert(screen, TONE_GOOD, SIGN_CHECK, "Card ready");
        SET(screen->detail, "The drive comes back");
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

void screen_compose_card_lock(screen_t *screen)
{
    memset(screen, 0, sizeof(*screen));
    screen->percent = SCREEN_NO_PROGRESS;
    alert(screen, TONE_WARN, SIGN_CARD, "SD card");
    SET(screen->detail, "Press the button to let the app change it");
}

void screen_compose_splash(const char *firmware, screen_t *screen)
{
    memset(screen, 0, sizeof(*screen));
    screen->view = VIEW_SPLASH;
    screen->percent = SCREEN_NO_PROGRESS;
    SET(screen->headline, "rdbg");
    SET(screen->detail, "%s", firmware);
}

screen_area_t screen_fit(int display_width, int display_height)
{
    int across = display_width / SCREEN_WIDTH, down = display_height / SCREEN_HEIGHT;
    int scale = across < down ? across : down;
    scale = scale > SCREEN_MAX_SCALE ? SCREEN_MAX_SCALE : scale;
    int width = SCREEN_WIDTH * scale, height = SCREEN_HEIGHT * scale;
    return (screen_area_t){.scale = scale,
                           .x = (display_width - width) / 2,
                           .y = (display_height - height) / 2,
                           .width = width,
                           .height = height};
}

typedef struct {
    uint16_t *pixels;
    int y;
} line_t;

static uint16_t blend(uint16_t under, uint16_t over, int level)
{
    if (level >= OPAQUE) {
        return over;
    }
    int red = (under >> 11) + (((over >> 11) - (under >> 11)) * level) / OPAQUE;
    int green = (under >> 5 & 63) + (((over >> 5 & 63) - (under >> 5 & 63)) * level) / OPAQUE;
    int blue = (under & 31) + (((over & 31) - (under & 31)) * level) / OPAQUE;
    return (uint16_t)(red << 11 | green << 5 | blue);
}

static void fill(const line_t *line, int left, int top, int width, int height, uint16_t color)
{
    if (line->y < top || line->y >= top + height) {
        return;
    }
    for (int x = left < 0 ? 0 : left; x < left + width && x < SCREEN_WIDTH; x++) {
        line->pixels[x] = color;
    }
}

static void draw_levels(const line_t *line, int left, int top, int width, int height, uint16_t offset, uint16_t color,
                        int limit)
{
    if (line->y < top || line->y >= top + height) {
        return;
    }
    const uint8_t *row = ASSET_DATA + offset + (size_t)(line->y - top) * ((width + 1) / 2);
    for (int i = 0; i < width; i++) {
        int x = left + i;
        int level = i % 2 == 0 ? row[i / 2] >> 4 : row[i / 2] & 15;
        if (level > 0 && x >= 0 && x < limit) {
            line->pixels[x] = blend(line->pixels[x], color, level);
        }
    }
}

static void draw_image(const line_t *line, const asset_image_t *image, int left, int top, uint16_t color)
{
    draw_levels(line, left, top, image->width, image->height, image->offset, color, SCREEN_WIDTH);
}

static const asset_glyph_t *glyph_of(const asset_font_t *font, char character)
{
    unsigned char code = (unsigned char)character;
    if (code < ASSET_FIRST_CHARACTER || code > ASSET_LAST_CHARACTER) {
        code = '?';
    }
    return &font->glyphs[code - ASSET_FIRST_CHARACTER];
}

static int text_width(const asset_font_t *font, const char *text, size_t length)
{
    int width = 0;
    for (size_t i = 0; i < length; i++) {
        width += glyph_of(font, text[i])->advance;
    }
    return width;
}

static void draw_text(const line_t *line, const asset_font_t *font, const char *text, size_t length, int left, int top,
                      uint16_t color, int limit)
{
    if (line->y < top || line->y >= top + font->line_height) {
        return;
    }
    for (size_t i = 0; i < length; i++) {
        const asset_glyph_t *glyph = glyph_of(font, text[i]);
        draw_levels(line, left + glyph->left, top + glyph->top, glyph->width, glyph->height, glyph->offset, color, limit);
        left += glyph->advance;
    }
}

static void draw_string(const line_t *line, const asset_font_t *font, const char *text, int left, int top,
                        uint16_t color, int limit)
{
    draw_text(line, font, text, strlen(text), left, top, color, limit);
}

static void draw_wrapped(const line_t *line, const char *text, int left, int top, uint16_t color, int lines)
{
    const asset_font_t *font = &ASSET_FONT_SMALL;
    int room = SCREEN_WIDTH - MARGIN - left;
    for (int row = 0; row < lines && *text != '\0'; row++) {
        size_t length = strlen(text), fitting = length;
        if (row < lines - 1) {
            while (fitting > 0 && text_width(font, text, fitting) > room) {
                fitting--;
                while (fitting > 0 && text[fitting] != ' ') {
                    fitting--;
                }
            }
            if (fitting == 0) {
                fitting = length;
            }
        }
        draw_text(line, font, text, fitting, left, top + row * font->line_height, color, SCREEN_WIDTH - MARGIN);
        text += fitting;
        text += *text == ' ';
    }
}

static void draw_pill(const line_t *line, int left, int top, int width, int height, uint16_t color)
{
    if (line->y < top || line->y >= top + height) {
        return;
    }
    int radius = height / 2;
    int twice = 2 * (line->y - top) + 1 - height;
    int inset = 0;
    while (inset < radius && (2 * (radius - inset) - 1) * (2 * (radius - inset) - 1) + twice * twice > height * height) {
        inset++;
    }
    fill(line, left + inset, top, width - 2 * inset, height, color);
}

static const asset_image_t *small_sign(uint8_t sign)
{
    switch (sign) {
    case SIGN_BLUETOOTH: return &ASSET_BLUETOOTH;
    case SIGN_MONITOR: return &ASSET_MONITOR;
    case SIGN_CARD: return &ASSET_CARD;
    case SIGN_WIFI: return &ASSET_WIFI;
    default: return NULL;
    }
}

static const asset_image_t *big_sign(uint8_t sign)
{
    switch (sign) {
    case SIGN_KEYBOARD: return &ASSET_KEYBOARD_BIG;
    case SIGN_MOUSE: return &ASSET_MOUSE_BIG;
    case SIGN_TRASH: return &ASSET_TRASH_BIG;
    case SIGN_CHECK: return &ASSET_CHECK_BIG;
    case SIGN_ALERT: return &ASSET_ALERT_BIG;
    case SIGN_DOWNLOAD: return &ASSET_DOWNLOAD_BIG;
    case SIGN_CARD: return &ASSET_CARD_BIG;
    default: return NULL;
    }
}

static void draw_bar(const line_t *line, const screen_t *screen)
{
    draw_image(line, &ASSET_MARK, MARGIN, BAR_TOP, YELLOW);
    int right = SCREEN_WIDTH - MARGIN;
    size_t length = strlen(screen->corner);
    int corner = right - text_width(&ASSET_FONT_SMALL, screen->corner, length);
    draw_text(line, &ASSET_FONT_SMALL, screen->corner, length, corner, BAR_TOP, GREY, SCREEN_WIDTH);
    if (screen->shows_windows) {
        corner -= ASSET_WINDOWS.width + 4;
        draw_image(line, &ASSET_WINDOWS, corner, BAR_TOP + 3, GREY);
    }
    draw_string(line, &ASSET_FONT_SMALL, screen->name, NAME_LEFT, BAR_TOP, WHITE, corner - 4);
}

static void draw_status(const line_t *line, const screen_t *screen)
{
    draw_bar(line, screen);
    draw_string(line, &ASSET_FONT_LARGE, screen->headline, MARGIN, HEADLINE_TOP, WHITE, SCREEN_WIDTH - MARGIN);
    uint16_t detail = screen->tone == TONE_WARN ? YELLOW : GREY;
    if (screen->view == VIEW_PROGRESS) {
        if (screen->percent == SCREEN_NO_PROGRESS) {
            draw_wrapped(line, screen->detail, MARGIN, DETAIL_TOP, detail, 2);
        } else {
            draw_string(line, &ASSET_FONT_SMALL, screen->detail, MARGIN, DETAIL_TOP, detail, SCREEN_WIDTH - MARGIN);
            int width = SCREEN_WIDTH - 2 * MARGIN;
            int done = width * (screen->percent > 100 ? 100 : screen->percent) / 100;
            draw_pill(line, MARGIN, PROGRESS_TOP, width, PROGRESS_HEIGHT, TRACK);
            if (done >= PROGRESS_HEIGHT) {
                draw_pill(line, MARGIN, PROGRESS_TOP, done, PROGRESS_HEIGHT, YELLOW);
            }
        }
        return;
    }
    draw_string(line, &ASSET_FONT_SMALL, screen->detail, MARGIN, DETAIL_TOP, detail, SCREEN_WIDTH - MARGIN);
    for (int i = 0; i < SCREEN_SLOTS; i++) {
        const asset_image_t *sign = small_sign(screen->slots[i].sign);
        if (sign == NULL) {
            continue;
        }
        int middle = i * SLOT_WIDTH + SLOT_WIDTH / 2;
        uint8_t lamp = screen->slots[i].lamp;
        if (lamp != LAMP_OFF) {
            draw_pill(line, middle - PILL_WIDTH / 2, SLOT_TOP, PILL_WIDTH, PILL_HEIGHT, lamp == LAMP_WARN ? YELLOW : WHITE);
        }
        draw_image(line, sign, middle - sign->width / 2, SLOT_TOP + (PILL_HEIGHT - sign->height) / 2,
                   lamp == LAMP_OFF ? DIM : BLACK);
    }
}

static void draw_alert(const line_t *line, const screen_t *screen)
{
    uint16_t paper = screen->tone == TONE_BAD ? RED : screen->tone == TONE_GOOD ? GREEN : YELLOW;
    uint16_t ink = screen->tone == TONE_BAD ? WHITE : BLACK;
    fill(line, 0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, paper);
    const asset_image_t *sign = big_sign(screen->sign);
    int left = ALERT_PLAIN_LEFT;
    if (sign != NULL) {
        draw_image(line, sign, ALERT_SIGN_LEFT, (SCREEN_HEIGHT - sign->height) / 2, ink);
        left = ALERT_TEXT_LEFT;
    }
    draw_string(line, &ASSET_FONT_LARGE, screen->headline, left, ALERT_HEADLINE_TOP, ink, SCREEN_WIDTH - MARGIN);
    draw_wrapped(line, screen->detail, left, ALERT_DETAIL_TOP, ink, DETAIL_LINES);
}

static void draw_splash(const line_t *line, const screen_t *screen)
{
    draw_image(line, &ASSET_MARK_BIG, SPLASH_MARK_LEFT, (SCREEN_HEIGHT - ASSET_MARK_BIG.height) / 2, YELLOW);
    draw_string(line, &ASSET_FONT_LARGE, screen->headline, SPLASH_TEXT_LEFT, HEADLINE_TOP, WHITE, SCREEN_WIDTH);
    draw_string(line, &ASSET_FONT_SMALL, screen->detail, SPLASH_TEXT_LEFT + 1, DETAIL_TOP, GREY, SCREEN_WIDTH);
}

void screen_draw_line(const screen_t *screen, int scale, int line, uint8_t *pixels)
{
    uint16_t row[SCREEN_WIDTH] = {0};
    const line_t drawn = {row, line / scale};
    switch (screen->view) {
    case VIEW_ALERT: draw_alert(&drawn, screen); break;
    case VIEW_SPLASH: draw_splash(&drawn, screen); break;
    default: draw_status(&drawn, screen); break;
    }
    for (int x = 0; x < SCREEN_WIDTH; x++) {
        for (int i = 0; i < scale; i++) {
            *pixels++ = (uint8_t)(row[x] >> 8);
            *pixels++ = (uint8_t)row[x];
        }
    }
}
