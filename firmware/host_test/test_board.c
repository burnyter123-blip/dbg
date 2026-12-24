/* Gives this file its own jsmn, for board files with more tokens than the firmware takes. */
#define JSMN_STATIC
#include "board.h"
#include "check.h"
#include <glob.h>

static const char EXAMPLE[] =
    "{\"name\":\"LILYGO T-Dongle-S3\",\"button\":0,"
    "\"display\":{\"driver\":\"st7735\",\"width\":160,\"height\":80,\"offset_x\":1,\"offset_y\":26,"
    "\"swap_xy\":true,\"mirror_x\":false,\"mirror_y\":true,\"bgr\":true,\"invert\":true,\"clock_mhz\":40,"
    "\"mosi\":3,\"clk\":5,\"cs\":4,\"dc\":2,\"reset\":1,\"backlight\":38,\"backlight_on\":0},"
    "\"led\":{\"type\":\"apa102\",\"data\":40,\"clock\":39},"
    "\"sd\":{\"type\":\"sdmmc\",\"clk\":12,\"cmd\":16,\"d0\":14,\"d1\":17,\"d2\":21,\"d3\":18}}";

static board_t board;

static void read_bytes(const char *bytes, size_t length)
{
    static json_t json;
    char text[BOARD_TEXT_SIZE];
    memset(text, 0xff, sizeof(text));
    memcpy(text, bytes, length < sizeof(text) ? length : sizeof(text));
    board_read(&board, &json, text);
}

/* The example with one part replaced. */
static void read_changed(const char *part, const char *replacement)
{
    char text[sizeof(EXAMPLE) + 256];
    const char *found = strstr(EXAMPLE, part);
    CHECK(found != NULL);
    int length = snprintf(text, sizeof(text), "%.*s%s%s", (int)(found - EXAMPLE), EXAMPLE, replacement,
                          found + strlen(part));
    CHECK(length > 0 && (size_t)length < sizeof(text));
    read_bytes(text, (size_t)length);
}

static void expect_problem(const char *part, const char *replacement, const char *problem)
{
    read_changed(part, replacement);
    CHECK_TEXT(board.problem, problem);
    CHECK(board.button == 0 && board.display.driver == DISPLAY_NONE);
    CHECK(board.led.type == LED_NONE && board.sd.type == SD_NONE);
}

static void check_t_dongle(void)
{
    CHECK_TEXT(board.problem, "");
    CHECK_TEXT(board.name, "LILYGO T-Dongle-S3");
    CHECK(board.button == 0);
    const board_display_t *display = &board.display;
    CHECK(display->driver == DISPLAY_ST7735 && display->width == 160 && display->height == 80);
    CHECK(display->offset_x == 1 && display->offset_y == 26);
    CHECK(display->swap_xy && !display->mirror_x && display->mirror_y && display->bgr && display->invert);
    CHECK(display->clock_mhz == 40 && display->mosi == 3 && display->clk == 5 && display->cs == 4);
    CHECK(display->dc == 2 && display->reset == 1 && display->backlight == 38 && display->backlight_on == 0);
    CHECK(board.led.type == LED_APA102 && board.led.data == 40 && board.led.clock == 39);
    const board_sd_t *sd = &board.sd;
    CHECK(sd->type == SD_SDMMC && sd->clk == 12 && sd->cmd == 16);
    CHECK(sd->d0 == 14 && sd->d1 == 17 && sd->d2 == 21 && sd->d3 == 18);
}

static void test_t_dongle(void)
{
    read_bytes("", 0);
    check_t_dongle();
    read_bytes(EXAMPLE, strlen(EXAMPLE));
    check_t_dongle();
}

static void test_other_hardware(void)
{
    const char *other = "{\"name\":\"\\u00dcbung \\\"1\\\"\",\"button\":14,"
                        "\"display\":{\"driver\":\"st7789\",\"width\":320,\"height\":170,\"offset_x\":0,\"offset_y\":35,"
                        "\"swap_xy\":true,\"mirror_x\":true,\"mirror_y\":false,\"bgr\":false,\"invert\":false,"
                        "\"clock_mhz\":80,\"mosi\":35,\"clk\":36,\"cs\":-1,\"dc\":37,\"reset\":-1,\"backlight\":-1,"
                        "\"backlight_on\":1},"
                        "\"led\":{\"type\":\"ws2812\",\"data\":48},"
                        "\"sd\":{\"type\":\"spi\",\"clk\":12,\"mosi\":11,\"miso\":13,\"cs\":10}}";
    read_bytes(other, strlen(other));
    CHECK_TEXT(board.problem, "");
    CHECK_TEXT(board.name, "Übung \"1\"");
    CHECK(board.button == 14 && board.display.driver == DISPLAY_ST7789 && board.display.mirror_x);
    CHECK(board.display.cs == BOARD_NO_PIN && board.display.reset == BOARD_NO_PIN);
    CHECK(board.display.backlight == BOARD_NO_PIN && board.display.backlight_on == 1);
    CHECK(board.led.type == LED_WS2812 && board.led.data == 48);
    CHECK(board.sd.type == SD_SPI && board.sd.clk == 12 && board.sd.mosi == 11);
    CHECK(board.sd.miso == 13 && board.sd.cs == 10);

    const char *bare = "{\"name\":\"bare\",\"button\":0,\"display\":null,\"led\":null,\"sd\":null}\n";
    read_bytes(bare, strlen(bare));
    CHECK_TEXT(board.problem, "");
    CHECK(board.display.driver == DISPLAY_NONE && board.led.type == LED_NONE && board.sd.type == SD_NONE);

    read_changed("\"d1\":17,\"d2\":21,\"d3\":18", "\"d1\":-1,\"d2\":-1,\"d3\":-1");
    CHECK_TEXT(board.problem, "");
    CHECK(board.sd.d0 == 14 && board.sd.d1 == BOARD_NO_PIN);
}

static void test_not_json(void)
{
    const char *not_json = "the configuration is not a JSON object";
    const char *invalid[] = {"{", "[]", "x", "{\"name\":\"a\"} x", "{\"name\":\"a}"};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        read_bytes(invalid[i], strlen(invalid[i]));
        CHECK_TEXT(board.problem, not_json);
        CHECK_TEXT(board.name, "unknown");
    }
    read_bytes("", 1);
    CHECK_TEXT(board.problem, not_json);
    read_bytes("{}", 2);
    CHECK_TEXT(board.problem, "name is missing");
}

static void test_length(void)
{
    char text[BOARD_JSON_MAX + 1];
    memset(text, ' ', sizeof(text));
    memcpy(text, EXAMPLE, strlen(EXAMPLE));
    read_bytes(text, BOARD_JSON_MAX);
    check_t_dongle();
    read_bytes(text, BOARD_JSON_MAX + 1);
    CHECK_TEXT(board.problem, "the configuration is longer than 2048 bytes");
}

static void test_keys(void)
{
    expect_problem("\"button\":0,", "", "button is missing");
    expect_problem("\"invert\":true,", "", "display.invert is missing");
    expect_problem("\"button\":0,", "\"button\":0,\"buton\":0,", "buton is unknown or given twice");
    expect_problem("\"button\":0,", "\"button\":0,\"button\":0,", "button is unknown or given twice");
    expect_problem("\"clock\":39", "\"clock\":39,\"x\":{\"y\":1}", "led.x is unknown or given twice");
    expect_problem("\"apa102\"", "\"ws2812\"", "led.clock is unknown or given twice");
    expect_problem("\"button\":0,", "\"button\":0,\"\xc3\":0,", "? is unknown or given twice");
    /* What could be read of the name helps to find the board. */
    CHECK_TEXT(board.name, "LILYGO T-Dongle-S3");
}

static void test_values(void)
{
    const char *name = "name must be a text of at most 40 bytes";
    read_changed("LILYGO T-Dongle-S3", "1234567890123456789012345678901234567890");
    CHECK_TEXT(board.problem, "");
    expect_problem("LILYGO T-Dongle-S3", "12345678901234567890123456789012345678901", name);
    expect_problem("LILYGO T-Dongle-S3", "a\xc3z", name);
    expect_problem("\"LILYGO T-Dongle-S3\"", "7", name);
    expect_problem("\"st7735\"", "\"ili9341\"", "display.driver must be \"st7735\" or \"st7789\"");
    expect_problem("\"st7735\"", "7735", "display.driver must be \"st7735\" or \"st7789\"");
    expect_problem("\"width\":160", "\"width\":159", "display.width must be a whole number from 160 to 320");
    expect_problem("\"width\":160", "\"width\":321", "display.width must be a whole number from 160 to 320");
    expect_problem("\"height\":80", "\"height\":79", "display.height must be a whole number from 80 to 320");
    expect_problem("\"height\":80", "\"height\":80.5", "display.height must be a whole number from 80 to 320");
    expect_problem("\"offset_x\":1", "\"offset_x\":-1", "display.offset_x must be a whole number from 0 to 320");
    expect_problem("\"offset_y\":26", "\"offset_y\":\"26\"", "display.offset_y must be a whole number from 0 to 320");
    expect_problem("\"bgr\":true", "\"bgr\":1", "display.bgr must be true or false");
    expect_problem("\"bgr\":true", "\"bgr\":\"true\"", "display.bgr must be true or false");
    expect_problem("\"clock_mhz\":40", "\"clock_mhz\":0", "display.clock_mhz must be a whole number from 1 to 80");
    expect_problem("\"backlight_on\":0", "\"backlight_on\":2", "display.backlight_on must be a whole number from 0 to 1");
    expect_problem("\"apa102\"", "\"sk6812\"", "led.type must be \"apa102\" or \"ws2812\"");
    expect_problem("\"sdmmc\"", "\"emmc\"", "sd.type must be \"sdmmc\" or \"spi\"");
    expect_problem("\"led\":{\"type\":\"apa102\",\"data\":40,\"clock\":39}", "\"led\":false",
                   "led must be an object or null");
    expect_problem("\"d2\":21", "\"d2\":-1", "sd.d1 to d3 must all be pins or all be -1");
}

static void test_pins(void)
{
    for (int pin = -2; pin <= 50; pin++) {
        char replacement[32];
        snprintf(replacement, sizeof(replacement), "\"button\":%d,", pin);
        read_changed("\"button\":0,", replacement);
        bool in_example = (pin >= 1 && pin <= 5) || pin == 12 || pin == 14 || (pin >= 16 && pin <= 18) || pin == 21 ||
                          (pin >= 38 && pin <= 40);
        bool allowed = (pin >= 0 && pin <= 18) || pin == 21 || (pin >= 33 && pin <= 48);
        CHECK((board.problem[0] == '\0') == (allowed && !in_example));
    }
    expect_problem("\"button\":0", "\"button\":-1", "button must be a whole number from 0 to 48");
    expect_problem("\"button\":0", "\"button\":19", "button is GPIO 19, which belongs to USB");
    expect_problem("\"cs\":4", "\"cs\":22", "display.cs is GPIO 22, which does not exist");
    expect_problem("\"d3\":18", "\"d3\":32", "sd.d3 is GPIO 32, which belongs to the flash");
    expect_problem("\"dc\":2", "\"dc\":3", "display.dc is GPIO 3, which is used twice");
    expect_problem("\"data\":40", "\"data\":0", "led.data is GPIO 0, which is used twice");
    expect_problem("\"dc\":2", "\"dc\":-1", "display.dc must be a whole number from 0 to 48");
}

/* Whatever is in the flash: either a valid board, or nothing is driven. */
static void test_damaged(void)
{
    srand(1);
    for (int i = 0; i < 100000; i++) {
        char text[sizeof(EXAMPLE)];
        memcpy(text, EXAMPLE, sizeof(EXAMPLE));
        for (int j = 1 + rand() % 3; j > 0; j--) {
            text[(size_t)rand() % strlen(EXAMPLE)] = (char)rand();
        }
        read_bytes(text, strlen(EXAMPLE));
        CHECK(board.problem[0] == '\0' || (board.display.driver == DISPLAY_NONE && board.led.type == LED_NONE &&
                                           board.sd.type == SD_NONE && board.button == 0));
    }
}

static void check_board_file(const char *path)
{
    static char text[65536];
    static jsmntok_t tokens[4096];
    FILE *file = fopen(path, "rb");
    CHECK(file != NULL);
    size_t length = fread(text, 1, sizeof(text), file);
    fclose(file);
    CHECK(length < sizeof(text));
    jsmn_parser parser;
    jsmn_init(&parser);
    int count = jsmn_parse(&parser, text, length, tokens, sizeof(tokens) / sizeof(tokens[0]));
    const char *problem = "there is no object \"board\"";
    for (int i = 1; i + 1 < count; i++) {
        const jsmntok_t *key = &tokens[i], *value = &tokens[i + 1];
        if (key->parent == 0 && key->end - key->start == 5 && memcmp(text + key->start, "board", 5) == 0 &&
            value->type == JSMN_OBJECT) {
            read_bytes(text + value->start, (size_t)(value->end - value->start));
            problem = board.problem;
        }
    }
    if (problem[0] != '\0') {
        fprintf(stderr, "%s: %s\n", path, problem);
        exit(1);
    }
}

static void test_boards_of_the_website(void)
{
    glob_t files;
    if (glob(BOARDS "/*.json", 0, NULL, &files) != 0) {
        printf("no files in " BOARDS "\n");
        return;
    }
    for (size_t i = 0; i < files.gl_pathc; i++) {
        check_board_file(files.gl_pathv[i]);
    }
    printf("%zu board files\n", files.gl_pathc);
    globfree(&files);
}

int main(void)
{
    RUN(test_t_dongle);
    RUN(test_other_hardware);
    RUN(test_not_json);
    RUN(test_length);
    RUN(test_keys);
    RUN(test_values);
    RUN(test_pins);
    RUN(test_damaged);
    RUN(test_boards_of_the_website);
}
