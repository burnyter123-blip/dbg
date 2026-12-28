#include "screen.h"

#include "screen_assets.h"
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

#define MARGIN 8
#define RIGHT (SCREEN_WIDTH - MARGIN)
#define BAR_TOP 5
#define NAME_LEFT 28
#define HEADLINE_TOP 20
#define DETAIL_TOP 43
#define DETAIL_PITCH 14
#define DETAIL_LINES 3
#define SLOT_TOP 60
#define PILL_WIDTH 30
#define PILL_HEIGHT 16
#define SLOT_PITCH ((SCREEN_WIDTH - 2 * MARGIN - PILL_WIDTH) / (SCREEN_SLOTS - 1))
#define PROGRESS_TOP 64
#define PROGRESS_HEIGHT 6
#define TILE_SIZE 36
#define TILE_RADIUS 9
#define ALERT_TEXT_LEFT (MARGIN + TILE_SIZE + 9)
#define SPLASH_MARK_LEFT 30
#define SPLASH_TEXT_LEFT 74

#define SET(field, ...) snprintf(field, sizeof(field), __VA_ARGS__)

static void begin(screen_t *screen, screen_view_t view)
{
    memset(screen, 0, sizeof(*screen));
    screen->percent = SCREEN_NO_PROGRESS;
    screen->view = view;
}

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

static void control(screen_t *screen, screen_sign_t sign, const char *headline)
{
    alert(screen, TONE_BAD, sign, headline);
    screen->fills = true;
    SET(screen->detail, "The app controls this PC");
}

static bool network_is(const screen_status_t *status, const char *state)
{
    return status->network_enabled && strcmp(status->network_state, state) == 0;
}

static bool compose_takeover(const screen_status_t *status, screen_t *screen)
{
    if (status->forget_countdown > 0) {
        alert(screen, TONE_BAD, SIGN_TRASH, "Forgetting");
        SET(screen->detail, "All phones in %u s. Let go to stop.", status->forget_countdown);
    } else if (status->forgotten) {
        alert(screen, TONE_GOOD, SIGN_CHECK, "Forgotten");
        SET(screen->detail, "Every phone has to pair again");
    } else if (status->input == INPUT_TYPING) {
        control(screen, SIGN_KEYBOARD, "Typing");
    } else if (status->input == INPUT_KEYS) {
        control(screen, SIGN_KEYBOARD, "Keys");
    } else if (status->input == INPUT_MOUSE) {
        control(screen, SIGN_MOUSE, "Mouse");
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

static bool is_linking(const screen_status_t *status)
{
    return status->ble == BLE_SECURING || (status->ble == BLE_ADVERTISING && status->pairing_open);
}

static void compose_slots(const screen_status_t *status, screen_t *screen)
{
    bool is_card_odd = !status->sd_present || status->boot_mode || status->agents_missing;
    screen->slots[0] = (screen_slot_t){SIGN_BLUETOOTH,
                                       status->ble == BLE_CONNECTED ? LAMP_ON : is_linking(status) ? LAMP_WARN : LAMP_OFF};
    screen->slots[1] = (screen_slot_t){SIGN_MONITOR, status->agent_connected ? LAMP_ON : LAMP_OFF};
    screen->slots[2] = (screen_slot_t){SIGN_CARD, is_card_odd ? LAMP_WARN : LAMP_ON};
    screen->slots[3] = (screen_slot_t){SIGN_WIFI, !status->network_enabled      ? LAMP_OFF
                                                  : network_is(status, "online") ? LAMP_ON
                                                                                 : LAMP_WARN};
}

void screen_compose(const screen_status_t *status, screen_t *screen)
{
    begin(screen, VIEW_STATUS);
    if (compose_takeover(status, screen)) {
        return;
    }
    SET(screen->name, "%s", status->device_name);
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
    if (is_linking(status)) {
        return (led_color_t){160, 100, 0};
    }
    if (status->ble == BLE_CONNECTED) {
        return status->agent_connected ? (led_color_t){0, 160, 0} : (led_color_t){0, 0, 200};
    }
    return status->agent_connected ? (led_color_t){0, 90, 90} : (led_color_t){30, 30, 30};
}

void screen_compose_setup(const setup_status_t *status, screen_t *screen)
{
    static const char *const FILE_STEPS[] = {
        [SETUP_COMPARING] = "Comparing",
        [SETUP_WRITING] = "Writing",
        [SETUP_CHECKING] = "Checking",
    };
    begin(screen, VIEW_PROGRESS);
    SET(screen->name, "SD card");
    switch (status->step) {
    case SETUP_LOCKED:
        alert(screen, TONE_WARN, SIGN_CARD, "SD card");
        SET(screen->detail, "Press the button to allow changes");
        break;
    case SETUP_WAITING:
    case SETUP_CONNECTED:
        say(screen, TONE_PLAIN, "SD card open");
        SET(screen->detail, "Hidden from the PC");
        break;
    case SETUP_FORMATTING:
        say(screen, TONE_WARN, "Formatting");
        SET(screen->detail, "Do not unplug");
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
        alert(screen, TONE_BAD, SIGN_ALERT, "Problem");
        SET(screen->detail, "%s", status->problem);
        break;
    case SETUP_DONE:
        alert(screen, TONE_GOOD, SIGN_CHECK, "Card ready");
        SET(screen->detail, "Back on the PC");
        break;
    }
}

led_color_t screen_setup_led(const setup_status_t *status)
{
    switch (status->step) {
    case SETUP_WAITING:
    case SETUP_LOCKED: return (led_color_t){160, 100, 0};
    case SETUP_PROBLEM: return (led_color_t){255, 0, 0};
    case SETUP_DONE: return (led_color_t){0, 160, 0};
    default: return (led_color_t){0, 0, 200};
    }
}

void screen_compose_splash(const char *firmware, screen_t *screen)
{
    begin(screen, VIEW_SPLASH);
    SET(screen->headline, "rdbg");
    SET(screen->detail, "%s", firmware);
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
    for (int x = left; x < left + width; x++) {
        line->pixels[x] = color;
    }
}

static void draw_levels(const line_t *line, int left, int top, int width, int height, uint16_t offset, uint16_t color)
{
    if (line->y < top || line->y >= top + height) {
        return;
    }
    const uint8_t *row = ASSETS.levels + offset + (size_t)(line->y - top) * ((width + 1) / 2);
    for (int i = 0; i < width; i++) {
        int x = left + i;
        int level = i % 2 == 0 ? row[i / 2] >> 4 : row[i / 2] & 15;
        if (level > 0 && x < RIGHT) {
            line->pixels[x] = blend(line->pixels[x], color, level);
        }
    }
}

static void draw_image(const line_t *line, const asset_image_t *image, int left, int top, uint16_t color)
{
    draw_levels(line, left, top, image->width, image->height, image->offset, color);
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
                      uint16_t color)
{
    if (line->y < top || line->y >= top + font->line_height) {
        return;
    }
    for (size_t i = 0; i < length; i++) {
        const asset_glyph_t *glyph = glyph_of(font, text[i]);
        draw_levels(line, left + glyph->left, top + glyph->top, glyph->width, glyph->height, glyph->offset, color);
        left += glyph->advance;
    }
}

static void draw_string(const line_t *line, const asset_font_t *font, const char *text, int left, int top, uint16_t color)
{
    draw_text(line, font, text, strlen(text), left, top, color);
}

static size_t fitting(const asset_font_t *font, const char *text, size_t length, int room)
{
    while (length > 0 && text_width(font, text, length) > room) {
        length--;
    }
    return length;
}

static void draw_shortened(const line_t *line, const asset_font_t *font, const char *text, int left, int top,
                           uint16_t color)
{
    static const char DOTS[] = "...";
    size_t length = strlen(text);
    if (text_width(font, text, length) <= RIGHT - left) {
        draw_text(line, font, text, length, left, top, color);
        return;
    }
    length = fitting(font, text, length, RIGHT - left - text_width(font, DOTS, strlen(DOTS)));
    while (length > 0 && text[length - 1] == ' ') {
        length--;
    }
    draw_text(line, font, text, length, left, top, color);
    draw_string(line, font, DOTS, left + text_width(font, text, length), top, color);
}

static size_t wrapped_length(const char *text, int room)
{
    size_t whole = strlen(text), length = fitting(&ASSETS.small, text, whole, room);
    if (length == whole) {
        return whole;
    }
    size_t word = length;
    while (word > 0 && text[word] != ' ') {
        word--;
    }
    return word > 0 ? word : length > 0 ? length : 1;
}

static int count_lines(const char *text, int room)
{
    int lines = 0;
    while (lines < DETAIL_LINES && *text != '\0') {
        text += wrapped_length(text, room);
        text += *text == ' ';
        lines++;
    }
    return lines;
}

static void draw_wrapped(const line_t *line, const char *text, int left, int top, uint16_t color)
{
    for (int row = 1; row < DETAIL_LINES; row++) {
        size_t length = wrapped_length(text, RIGHT - left);
        draw_text(line, &ASSETS.small, text, length, left, top, color);
        text += length;
        text += *text == ' ';
        top += DETAIL_PITCH;
    }
    draw_shortened(line, &ASSETS.small, text, left, top, color);
}

static void draw_rounded(const line_t *line, int left, int top, int width, int height, int radius, uint16_t color)
{
    int row = line->y - top;
    if (row < 0 || row >= height) {
        return;
    }
    int edge = row < height - 1 - row ? row : height - 1 - row;
    int inset = 0;
    if (edge < radius) {
        int down = 2 * (radius - edge) - 1;
        while (inset < radius && (2 * (radius - inset) - 1) * (2 * (radius - inset) - 1) + down * down > 4 * radius * radius) {
            inset++;
        }
    }
    fill(line, left + inset, top, width - 2 * inset, height, color);
}

static void draw_pill(const line_t *line, int left, int top, int width, int height, uint16_t color)
{
    draw_rounded(line, left, top, width, height, height / 2, color);
}

static const asset_image_t *const SMALL_SIGNS[] = {
    [SIGN_BLUETOOTH] = &ASSETS.bluetooth,
    [SIGN_MONITOR] = &ASSETS.monitor,
    [SIGN_CARD] = &ASSETS.card,
    [SIGN_WIFI] = &ASSETS.wifi,
};

static const asset_image_t *const BIG_SIGNS[] = {
    [SIGN_CARD] = &ASSETS.card_big,
    [SIGN_KEYBOARD] = &ASSETS.keyboard_big,
    [SIGN_MOUSE] = &ASSETS.mouse_big,
    [SIGN_TRASH] = &ASSETS.trash_big,
    [SIGN_CHECK] = &ASSETS.check_big,
    [SIGN_ALERT] = &ASSETS.alert_big,
};

static void draw_progress(const line_t *line, int percent)
{
    int width = RIGHT - MARGIN;
    int done = width * (percent > 100 ? 100 : percent) / 100;
    draw_pill(line, MARGIN, PROGRESS_TOP, width, PROGRESS_HEIGHT, TRACK);
    if (done >= PROGRESS_HEIGHT) {
        draw_pill(line, MARGIN, PROGRESS_TOP, done, PROGRESS_HEIGHT, YELLOW);
    }
}

static void draw_slots(const line_t *line, const screen_slot_t slots[SCREEN_SLOTS])
{
    for (int i = 0; i < SCREEN_SLOTS; i++) {
        const asset_image_t *sign = SMALL_SIGNS[slots[i].sign];
        int left = MARGIN + i * SLOT_PITCH;
        uint8_t lamp = slots[i].lamp;
        if (lamp != LAMP_OFF) {
            draw_pill(line, left, SLOT_TOP, PILL_WIDTH, PILL_HEIGHT, lamp == LAMP_WARN ? YELLOW : WHITE);
        }
        draw_image(line, sign, left + (PILL_WIDTH - sign->width) / 2, SLOT_TOP + (PILL_HEIGHT - sign->height) / 2,
                   lamp == LAMP_OFF ? DIM : BLACK);
    }
}

static void draw_status(const line_t *line, const screen_t *screen)
{
    draw_image(line, &ASSETS.mark, MARGIN, BAR_TOP, YELLOW);
    draw_shortened(line, &ASSETS.small, screen->name, NAME_LEFT, BAR_TOP, WHITE);
    draw_shortened(line, &ASSETS.large, screen->headline, MARGIN, HEADLINE_TOP, WHITE);
    draw_shortened(line, &ASSETS.small, screen->detail, MARGIN, DETAIL_TOP, screen->tone == TONE_WARN ? YELLOW : GREY);
    if (screen->view == VIEW_STATUS) {
        draw_slots(line, screen->slots);
    } else if (screen->percent != SCREEN_NO_PROGRESS) {
        draw_progress(line, screen->percent);
    }
}

static void draw_alert(const line_t *line, const screen_t *screen)
{
    uint16_t color = screen->tone == TONE_BAD ? RED : screen->tone == TONE_GOOD ? GREEN : YELLOW;
    uint16_t tile = color, ink = screen->tone == TONE_BAD ? WHITE : BLACK, detail = GREY;
    if (screen->fills) {
        fill(line, 0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, color);
        tile = WHITE;
        ink = color;
        detail = WHITE;
    }
    draw_rounded(line, MARGIN, (SCREEN_HEIGHT - TILE_SIZE) / 2, TILE_SIZE, TILE_SIZE, TILE_RADIUS, tile);
    const asset_image_t *sign = BIG_SIGNS[screen->sign];
    draw_image(line, sign, MARGIN + (TILE_SIZE - sign->width) / 2, (SCREEN_HEIGHT - sign->height) / 2, ink);
    int lines = count_lines(screen->detail, RIGHT - ALERT_TEXT_LEFT);
    int headline = ASSETS.medium.line_height;
    int top = (SCREEN_HEIGHT - headline - lines * DETAIL_PITCH) / 2;
    draw_shortened(line, &ASSETS.medium, screen->headline, ALERT_TEXT_LEFT, top, WHITE);
    draw_wrapped(line, screen->detail, ALERT_TEXT_LEFT, top + headline, detail);
}

static void draw_splash(const line_t *line, const screen_t *screen)
{
    draw_image(line, &ASSETS.mark_big, SPLASH_MARK_LEFT, (SCREEN_HEIGHT - ASSETS.mark_big.height) / 2, YELLOW);
    draw_string(line, &ASSETS.large, screen->headline, SPLASH_TEXT_LEFT, HEADLINE_TOP, WHITE);
    draw_string(line, &ASSETS.small, screen->detail, SPLASH_TEXT_LEFT + 1, DETAIL_TOP, GREY);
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
