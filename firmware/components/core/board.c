#include "board.h"

#include "utf8.h"
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define PIN_BOOT 0
#define LAST_PIN 48

/* Marks a key as read, so that what is left over can be found. */
#define KEY_READ (-1)

/* Pins, offsets and orientation are LILYGO's, from examples/lcd in
 * github.com/Xinyuan-LilyGO/T-Dongle-S3 (MIT License). */
static const char T_DONGLE_S3[] =
    "{\"name\":\"LILYGO T-Dongle-S3\",\"button\":0,"
    "\"display\":{\"driver\":\"st7735\",\"width\":160,\"height\":80,\"offset_x\":1,\"offset_y\":26,"
    "\"swap_xy\":true,\"mirror_x\":false,\"mirror_y\":true,\"bgr\":true,\"invert\":true,\"clock_mhz\":40,"
    "\"mosi\":3,\"clk\":5,\"cs\":4,\"dc\":2,\"reset\":1,\"backlight\":38,\"backlight_on\":0},"
    "\"led\":{\"type\":\"apa102\",\"data\":40,\"clock\":39},"
    "\"sd\":{\"type\":\"sdmmc\",\"clk\":12,\"cmd\":16,\"d0\":14,\"d1\":17,\"d2\":21,\"d3\":18}}";

/* Reading goes on after a problem; the first one is kept. */
typedef struct {
    json_t *json;
    char *problem;
    size_t problem_size;
    uint64_t used_pins;
    /* The object being read, and its name with a dot. */
    int object;
    const char *prefix;
} reader_t;

static void fail(reader_t *reader, const char *key, const char *what)
{
    if (reader->problem[0] == '\0') {
        snprintf(reader->problem, reader->problem_size, "%s%s %s", reader->prefix, key, what);
    }
}

static int read_member(reader_t *reader, const char *key)
{
    int token = json_member(reader->json, reader->object, key);
    if (token == JSON_NONE) {
        fail(reader, key, "is missing");
    } else {
        reader->json->tokens[token - 1].size = KEY_READ;
    }
    return token;
}

static bool is_literal(const reader_t *reader, int token, const char *literal)
{
    if (token == JSON_NONE || reader->json->tokens[token].type != JSMN_PRIMITIVE) {
        return false;
    }
    const jsmntok_t *found = &reader->json->tokens[token];
    size_t length = strlen(literal);
    return (size_t)(found->end - found->start) == length &&
           memcmp(reader->json->text + found->start, literal, length) == 0;
}

static int read_integer(reader_t *reader, const char *key, int minimum, int maximum)
{
    long value;
    if (!json_integer(reader->json, read_member(reader, key), minimum, maximum, &value)) {
        char what[48];
        snprintf(what, sizeof(what), "must be a whole number from %d to %d", minimum, maximum);
        fail(reader, key, what);
        return minimum;
    }
    return (int)value;
}

static bool read_boolean(reader_t *reader, const char *key)
{
    int token = read_member(reader, key);
    bool value = is_literal(reader, token, "true");
    if (!value && !is_literal(reader, token, "false")) {
        fail(reader, key, "must be true or false");
    }
    return value;
}

/* Index of the text among the two choices. */
static int read_choice(reader_t *reader, const char *key, const char *first, const char *second)
{
    const char *text = json_string(reader->json, read_member(reader, key));
    if (text == NULL || (strcmp(text, first) != 0 && strcmp(text, second) != 0)) {
        char what[48];
        snprintf(what, sizeof(what), "must be \"%s\" or \"%s\"", first, second);
        fail(reader, key, what);
        return 0;
    }
    return strcmp(text, second) == 0;
}

static int read_pin(reader_t *reader, const char *key)
{
    int pin = read_integer(reader, key, 0, LAST_PIN);
    const char *reason = NULL;
    if (pin == 19 || pin == 20) {
        reason = "belongs to USB";
    } else if (pin >= 22 && pin <= 25) {
        reason = "does not exist";
    } else if (pin >= 26 && pin <= 32) {
        reason = "belongs to the flash";
    } else if (reader->used_pins >> pin & 1) {
        reason = "is used twice";
    }
    if (reason != NULL) {
        char what[48];
        snprintf(what, sizeof(what), "is GPIO %d, which %s", pin, reason);
        fail(reader, key, what);
    }
    reader->used_pins |= 1ULL << pin;
    return pin;
}

static int read_optional_pin(reader_t *reader, const char *key)
{
    int token = json_member(reader->json, reader->object, key);
    if (is_literal(reader, token, "-1")) {
        read_member(reader, key);
        return BOARD_NO_PIN;
    }
    return read_pin(reader, key);
}

static void end_object(reader_t *reader)
{
    const json_t *json = reader->json;
    for (int i = reader->object + 1; i < json->count; i++) {
        const jsmntok_t *token = &json->tokens[i];
        if (token->parent == reader->object && token->size != KEY_READ) {
            char key[24];
            snprintf(key, sizeof(key), "%.*s", token->end - token->start, json->text + token->start);
            fail(reader, key, "is unknown or given twice");
        }
    }
    reader->object = 0;
    reader->prefix = "";
}

/* False if the member is null. */
static bool begin_object(reader_t *reader, const char *key, const char *prefix)
{
    int token = read_member(reader, key);
    if (is_literal(reader, token, "null")) {
        return false;
    }
    if (token == JSON_NONE || reader->json->tokens[token].type != JSMN_OBJECT) {
        fail(reader, key, "must be an object or null");
        return false;
    }
    reader->object = token;
    reader->prefix = prefix;
    return true;
}

static void read_name(reader_t *reader, char name[BOARD_NAME_MAX + 1])
{
    const char *text = json_string(reader->json, read_member(reader, "name"));
    bool valid = text != NULL && strlen(text) <= BOARD_NAME_MAX;
    uint32_t character;
    for (const char *rest = text; valid && *rest != '\0';) {
        valid = utf8_next(&rest, &character);
    }
    if (valid) {
        strcpy(name, text);
    } else {
        fail(reader, "name", "must be a text of at most 40 bytes");
    }
}

static void read_display(reader_t *reader, board_display_t *display)
{
    if (!begin_object(reader, "display", "display.")) {
        return;
    }
    display->driver = read_choice(reader, "driver", "st7735", "st7789") ? DISPLAY_ST7789 : DISPLAY_ST7735;
    display->width = read_integer(reader, "width", 160, 320);
    display->height = read_integer(reader, "height", 80, 320);
    display->offset_x = read_integer(reader, "offset_x", 0, 320);
    display->offset_y = read_integer(reader, "offset_y", 0, 320);
    display->swap_xy = read_boolean(reader, "swap_xy");
    display->mirror_x = read_boolean(reader, "mirror_x");
    display->mirror_y = read_boolean(reader, "mirror_y");
    display->bgr = read_boolean(reader, "bgr");
    display->invert = read_boolean(reader, "invert");
    display->clock_mhz = read_integer(reader, "clock_mhz", 1, 80);
    display->mosi = read_pin(reader, "mosi");
    display->clk = read_pin(reader, "clk");
    display->cs = read_optional_pin(reader, "cs");
    display->dc = read_pin(reader, "dc");
    display->reset = read_optional_pin(reader, "reset");
    display->backlight = read_optional_pin(reader, "backlight");
    display->backlight_on = read_integer(reader, "backlight_on", 0, 1);
    end_object(reader);
}

static void read_led(reader_t *reader, board_led_t *led)
{
    if (!begin_object(reader, "led", "led.")) {
        return;
    }
    led->type = read_choice(reader, "type", "apa102", "ws2812") ? LED_WS2812 : LED_APA102;
    led->data = read_pin(reader, "data");
    if (led->type == LED_APA102) {
        led->clock = read_pin(reader, "clock");
    }
    end_object(reader);
}

static void read_sd(reader_t *reader, board_sd_t *sd)
{
    if (!begin_object(reader, "sd", "sd.")) {
        return;
    }
    sd->type = read_choice(reader, "type", "sdmmc", "spi") ? SD_SPI : SD_SDMMC;
    sd->clk = read_pin(reader, "clk");
    if (sd->type == SD_SPI) {
        sd->mosi = read_pin(reader, "mosi");
        sd->miso = read_pin(reader, "miso");
        sd->cs = read_pin(reader, "cs");
    } else {
        sd->cmd = read_pin(reader, "cmd");
        sd->d0 = read_pin(reader, "d0");
        sd->d1 = read_optional_pin(reader, "d1");
        sd->d2 = read_optional_pin(reader, "d2");
        sd->d3 = read_optional_pin(reader, "d3");
        int missing = (sd->d1 == BOARD_NO_PIN) + (sd->d2 == BOARD_NO_PIN) + (sd->d3 == BOARD_NO_PIN);
        if (missing != 0 && missing != 3) {
            fail(reader, "d1", "to d3 must all be pins or all be -1");
        }
    }
    end_object(reader);
}

void board_set_problem(board_t *board, const char *problem)
{
    board_t broken = {.button = PIN_BOOT};
    strcpy(broken.name, board->name[0] != '\0' ? board->name : "unknown");
    snprintf(broken.problem, sizeof(broken.problem), "%s", problem);
    /* It may quote a damaged key. */
    for (char *c = broken.problem; *c != '\0'; c++) {
        if (*c < ' ' || *c > '~') {
            *c = '?';
        }
    }
    *board = broken;
}

void board_read(board_t *board, json_t *json, char text[BOARD_TEXT_SIZE])
{
    *board = (board_t){0};
    if ((unsigned char)text[0] == 0xff) {
        memcpy(text, T_DONGLE_S3, sizeof(T_DONGLE_S3));
        text[sizeof(T_DONGLE_S3) - 1] = (char)0xff;
    }
    const char *end = memchr(text, 0xff, BOARD_TEXT_SIZE);
    if (end == NULL) {
        board_set_problem(board, "the configuration is longer than 2048 bytes");
        return;
    }
    if (!json_parse(json, text, (size_t)(end - text))) {
        board_set_problem(board, "the configuration is not a JSON object");
        return;
    }
    char problem[sizeof(board->problem)] = "";
    reader_t reader = {.json = json, .problem = problem, .problem_size = sizeof(problem), .prefix = ""};
    read_name(&reader, board->name);
    board->button = read_pin(&reader, "button");
    read_display(&reader, &board->display);
    read_led(&reader, &board->led);
    read_sd(&reader, &board->sd);
    end_object(&reader);
    if (problem[0] != '\0') {
        board_set_problem(board, problem);
    }
}
