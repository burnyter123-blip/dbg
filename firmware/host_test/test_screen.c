#include "check.h"
#include "screen.h"

static screen_status_t status = {.os = OS_WINDOWS,
                                 .layout = LAYOUT_DE,
                                 .firmware = "0.1.0",
                                 .device_name = "rdbg-A1B2",
                                 .sd_present = true,
                                 .msc_image = "agent"};
static screen_t screen;

/* With a directory as argument, every screen is also written as an image. */
static const char *image_directory;

static void draw(const char *name)
{
    static uint8_t pixels[SCREEN_HEIGHT][SCREEN_WIDTH * 2];
    for (int line = 0; line < SCREEN_HEIGHT; line++) {
        screen_draw_line(&screen, 1, line, pixels[line]);
    }
    if (image_directory == NULL) {
        return;
    }
    char path[512];
    snprintf(path, sizeof(path), "%s/%s.ppm", image_directory, name);
    FILE *file = fopen(path, "wb");
    CHECK(file != NULL);
    fprintf(file, "P6 %d %d 255\n", SCREEN_WIDTH, SCREEN_HEIGHT);
    const uint8_t *bytes = &pixels[0][0];
    for (int i = 0; i < SCREEN_WIDTH * SCREEN_HEIGHT; i++) {
        uint16_t color = (uint16_t)(bytes[i * 2] << 8 | bytes[i * 2 + 1]);
        fputc((color >> 11) * 255 / 31, file);
        fputc((color >> 5 & 63) * 255 / 63, file);
        fputc((color & 31) * 255 / 31, file);
    }
    fclose(file);
}

static void compose(const char *name)
{
    screen_compose(&status, &screen);
    draw(name);
}

static void test_idle(void)
{
    compose("idle");
    CHECK_TEXT(screen.rows[0].text, "WINDOWS DE  0.1.0");
    CHECK_TEXT(screen.rows[1].text, "Agent: none");
    CHECK_TEXT(screen.rows[2].text, "BLE: rdbg-A1B2");
    CHECK_TEXT(screen.rows[3].text, "Drive: agent");
    CHECK_TEXT(screen.rows[4].text, "No input");
}

static void test_boot_mode(void)
{
    status.boot_mode = true;
    status.msc_image = "rescue";
    compose("boot");
    CHECK_TEXT(screen.rows[3].text, "Boot: rescue");
    status.boot_mode = false;
    status.msc_image = "agent";
}

static void test_pairing(void)
{
    status.pairing_open = true;
    compose("pairing");
    CHECK_TEXT(screen.rows[2].text, "Pair: rdbg-A1B2");
    led_color_t open = screen_led(&status);
    CHECK(open.red == 160 && open.green == 100);
    status.ble = BLE_CONNECTED;
    compose("connected");
    CHECK_TEXT(screen.rows[2].text, "App: connected");
    status.ble = BLE_ADVERTISING;
    status.pairing_open = false;
    CHECK(screen_led(&status).red != 160);
}

static void test_forgetting(void)
{
    status.ble = BLE_CONNECTED;
    status.forget_countdown = 8;
    compose("forget");
    CHECK_TEXT(screen.rows[2].text, "Forget phones: 8 s");
    status.forget_countdown = 0;
    status.forgotten = true;
    compose("forgotten");
    CHECK_TEXT(screen.rows[2].text, "All phones forgotten");
    status.forgotten = false;
    status.ble = BLE_ADVERTISING;
}

static void test_input_is_always_visible(void)
{
    status.ble = BLE_CONNECTED;
    status.agent_connected = true;
    status.app_attached = true;
    compose("session");
    CHECK_TEXT(screen.rows[2].text, "App: in session");
    for (input_activity_t input = INPUT_TYPING; input <= INPUT_MOUSE; input++) {
        status.input = input;
        compose(input == INPUT_TYPING ? "typing" : input == INPUT_KEYS ? "keys" : "mouse");
        CHECK(screen.rows[4].background == 0xf800);
        led_color_t led = screen_led(&status);
        CHECK(led.red == 255 && led.green == 0 && led.blue == 0);
    }
    status.input = INPUT_NONE;
    CHECK(screen_led(&status).red == 0);
}

static void test_card_problems(void)
{
    status.volume_label_wrong = true;
    compose("label");
    CHECK_TEXT(screen.rows[3].text, "SD label not RDBG");
    status.sd_present = false;
    compose("nocard");
    CHECK_TEXT(screen.rows[3].text, "Drive: no SD card");
}

static void compose_setup(const char *name, const setup_status_t *setup)
{
    screen_compose_setup(setup, "0.1.0", &screen);
    draw(name);
    CHECK_TEXT(screen.rows[0].text, "CARD SETUP  0.1.0");
}

static void test_card_setup(void)
{
    setup_status_t setup = {.step = SETUP_WAITING};
    compose_setup("setup-waiting", &setup);
    CHECK_TEXT(screen.rows[1].text, "Waiting for browser");
    CHECK_TEXT(screen.rows[2].text, "Choose this device");
    CHECK_TEXT(screen.rows[3].text, "on the website");
    CHECK(screen_setup_led(&setup).red == 160);
    setup.step = SETUP_CONNECTED;
    compose_setup("setup-connected", &setup);
    setup.step = SETUP_FORMATTING;
    compose_setup("setup-formatting", &setup);
    setup = (setup_status_t){.step = SETUP_WRITING, .file = "rescue.img", .bytes_done = 100000000, .bytes_total = 134217728};
    compose_setup("setup-writing", &setup);
    CHECK_TEXT(screen.rows[1].text, "Writing");
    CHECK_TEXT(screen.rows[2].text, "rescue.img");
    CHECK_TEXT(screen.rows[3].text, "74 %");
    CHECK(screen_setup_led(&setup).blue == 200);
    setup.step = SETUP_CHECKING;
    setup.bytes_done = setup.bytes_total;
    compose_setup("setup-checking", &setup);
    CHECK_TEXT(screen.rows[3].text, "100 %");
    setup.step = SETUP_COMPARING;
    setup.bytes_done = setup.bytes_total = 0;
    compose_setup("setup-comparing", &setup);
    CHECK_TEXT(screen.rows[3].text, "0 %");
    setup = (setup_status_t){.step = SETUP_PROBLEM, .problem = "The SD card does not answer. Was it removed?"};
    compose_setup("setup-problem", &setup);
    CHECK_TEXT(screen.rows[2].text, "The SD card does not");
    CHECK_TEXT(screen.rows[3].text, "answer. Was it");
    CHECK_TEXT(screen.rows[4].text, "removed?");
    CHECK(screen_setup_led(&setup).red == 255);
    setup.problem = "abcdefghijklmnopqrstuvwxyz";
    compose_setup("setup-long-word", &setup);
    CHECK_TEXT(screen.rows[2].text, "abcdefghijklmnopqrst");
    CHECK_TEXT(screen.rows[3].text, "uvwxyz");
    setup.step = SETUP_DONE;
    compose_setup("setup-done", &setup);
    CHECK_TEXT(screen.rows[1].text, "Card is ready");
    CHECK(screen_setup_led(&setup).green == 160);
}

static void check_area(int display_width, int display_height, screen_area_t expected)
{
    screen_area_t area = screen_fit(display_width, display_height);
    CHECK(area.scale == expected.scale && area.x == expected.x && area.y == expected.y);
    CHECK(area.width == expected.width && area.height == expected.height);
}

static void test_fits_every_display(void)
{
    check_area(160, 80, (screen_area_t){.scale = 1, .x = 0, .y = 0, .width = 160, .height = 80});
    check_area(161, 128, (screen_area_t){.scale = 1, .x = 0, .y = 24, .width = 160, .height = 80});
    check_area(240, 240, (screen_area_t){.scale = 1, .x = 40, .y = 80, .width = 160, .height = 80});
    check_area(320, 159, (screen_area_t){.scale = 1, .x = 80, .y = 39, .width = 160, .height = 80});
    check_area(320, 170, (screen_area_t){.scale = 2, .x = 0, .y = 5, .width = 320, .height = 160});
    check_area(320, 320, (screen_area_t){.scale = 2, .x = 0, .y = 80, .width = 320, .height = 160});
}

static void test_enlarged(void)
{
    screen_compose(&status, &screen);
    uint8_t small[SCREEN_WIDTH * 2], large[SCREEN_WIDTH * 2 * 2];
    int lit = 0;
    for (int line = 0; line < SCREEN_HEIGHT * 2; line++) {
        screen_draw_line(&screen, 1, line / 2, small);
        screen_draw_line(&screen, 2, line, large);
        for (int x = 0; x < SCREEN_WIDTH * 2; x++) {
            CHECK(memcmp(&large[x * 2], &small[x / 2 * 2], 2) == 0);
            lit += large[x * 2] != 0;
        }
    }
    CHECK(lit > 0);
}

int main(int argc, char **argv)
{
    image_directory = argc > 1 ? argv[1] : NULL;
    RUN(test_idle);
    RUN(test_boot_mode);
    RUN(test_pairing);
    RUN(test_forgetting);
    RUN(test_input_is_always_visible);
    RUN(test_card_problems);
    RUN(test_card_setup);
    RUN(test_fits_every_display);
    RUN(test_enlarged);
}
