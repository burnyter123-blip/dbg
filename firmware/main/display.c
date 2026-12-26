#include "display.h"

#include "ble.h"
#include "bridge.h"
#include "card_setup.h"
#include "device.h"
#include "driver/gpio.h"
#include "driver/rmt_tx.h"
#include "driver/spi_master.h"
#include "esp_attr.h"
#include "esp_check.h"
#include "esp_lcd_panel_io.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "rom/ets_sys.h"
#include "screen.h"
#include "soc/soc_caps.h"
#include "net.h"
#include "storage.h"
#include <string.h>
#include <sys/param.h>

#define LCD_SWRESET 0x01
#define LCD_SLPOUT 0x11
#define LCD_INVOFF 0x20
#define LCD_INVON 0x21
#define LCD_CASET 0x2a
#define LCD_RASET 0x2b
#define LCD_RAMWR 0x2c
#define LCD_MADCTL 0x36
#define MADCTL_BGR 0x08
#define MADCTL_SWAP_XY 0x20
#define MADCTL_MIRROR_X 0x40
#define MADCTL_MIRROR_Y 0x80

#define BUFFER_BYTES (SCREEN_WIDTH * SCREEN_BAND_HEIGHT * 2)
#define REFRESH_MS 50
#define SPLASH_MS 1800
#define LED_BRIGHTNESS 6
#define WS2812_TICKS_PER_US 10

typedef struct {
    uint8_t command;
    uint8_t length;
    uint8_t data[16];
} lcd_command_t;

/* This sequence is LILYGO's, from examples/lcd in github.com/Xinyuan-LilyGO/T-Dongle-S3 (MIT License). */
static const lcd_command_t START_ST7735[] = {
    {0xb1, 3, {0x05, 0x3a, 0x3a}},
    {0xb2, 3, {0x05, 0x3a, 0x3a}},
    {0xb3, 6, {0x05, 0x3a, 0x3a, 0x05, 0x3a, 0x3a}},
    {0xb4, 1, {0x03}},
    {0xc0, 3, {0x62, 0x02, 0x04}},
    {0xc1, 1, {0xc0}},
    {0xc2, 2, {0x0d, 0x00}},
    {0xc3, 2, {0x8d, 0x6a}},
    {0xc4, 2, {0x8d, 0xee}},
    {0xc5, 1, {0x0e}},
    {LCD_INVON, 0, {0}},
    {0x3a, 1, {0x05}},
    {0xe0, 16, {0x10, 0x0e, 0x02, 0x03, 0x0e, 0x07, 0x02, 0x07, 0x0a, 0x12, 0x27, 0x37, 0x00, 0x0d, 0x0e, 0x10}},
    {0xe1, 16, {0x10, 0x0e, 0x03, 0x03, 0x0f, 0x06, 0x02, 0x08, 0x0a, 0x13, 0x26, 0x36, 0x00, 0x0d, 0x0e, 0x10}},
    {LCD_MADCTL, 0, {0}},
    {0x13, 0, {0}},
    {0x29, 0, {0}},
};

static const lcd_command_t START_ST7789[] = {
    {LCD_MADCTL, 0, {0}},
    {0x3a, 1, {0x55}},
    {0xb0, 2, {0x00, 0xf0}},
    {LCD_INVON, 0, {0}},
    {0x13, 0, {0}},
    {0x29, 0, {0}},
};

static const board_display_t *display;
static const board_led_t *led;
static display_source_t source;
static screen_area_t area;
static esp_lcd_panel_io_handle_t lcd;
static SemaphoreHandle_t pixels_sent;
static DMA_ATTR uint8_t pixels[BUFFER_BYTES];
static rmt_channel_handle_t ws2812;
static rmt_encoder_handle_t ws2812_encoder;

static void send_command(uint8_t command, const uint8_t *data, size_t length)
{
    ESP_ERROR_CHECK(esp_lcd_panel_io_tx_param(lcd, command, data, length));
}

static bool IRAM_ATTR on_pixels_sent(esp_lcd_panel_io_handle_t io, esp_lcd_panel_io_event_data_t *event, void *context)
{
    BaseType_t woken = pdFALSE;
    xSemaphoreGiveFromISR(pixels_sent, &woken);
    return woken == pdTRUE;
}

static void set_output(int pin, int level)
{
    ESP_ERROR_CHECK(gpio_reset_pin(pin));
    ESP_ERROR_CHECK(gpio_set_level(pin, level));
    ESP_ERROR_CHECK(gpio_set_direction(pin, GPIO_MODE_OUTPUT));
}

static void send_start_sequence(const lcd_command_t *sequence, size_t count)
{
    const uint8_t orientation = (display->bgr ? MADCTL_BGR : 0) | (display->swap_xy ? MADCTL_SWAP_XY : 0) |
                                (display->mirror_x ? MADCTL_MIRROR_X : 0) | (display->mirror_y ? MADCTL_MIRROR_Y : 0);
    for (size_t i = 0; i < count; i++) {
        if (sequence[i].command == LCD_MADCTL) {
            send_command(LCD_MADCTL, &orientation, 1);
        } else if (sequence[i].command == LCD_INVON) {
            send_command(display->invert ? LCD_INVON : LCD_INVOFF, NULL, 0);
        } else {
            send_command(sequence[i].command, sequence[i].data, sequence[i].length);
        }
    }
}

static void send_window(uint8_t command, int first, int last)
{
    send_command(command, (const uint8_t[]){first >> 8, first & 0xff, last >> 8, last & 0xff}, 4);
}

static void send_pixels(int x, int y, int width, int height)
{
    x += display->offset_x;
    y += display->offset_y;
    send_window(LCD_CASET, x, x + width - 1);
    send_window(LCD_RASET, y, y + height - 1);
    ESP_ERROR_CHECK(esp_lcd_panel_io_tx_color(lcd, LCD_RAMWR, pixels, width * height * 2));
    xSemaphoreTake(pixels_sent, portMAX_DELAY);
}

static void clear_lcd(void)
{
    memset(pixels, 0, sizeof(pixels));
    int step = BUFFER_BYTES / 2 / display->width;
    for (int y = 0; y < display->height; y += step) {
        send_pixels(0, y, display->width, MIN(step, display->height - y));
    }
}

static void start_lcd(void)
{
    pixels_sent = xSemaphoreCreateBinary();
    const spi_bus_config_t bus = {
        .mosi_io_num = display->mosi,
        .miso_io_num = -1,
        .sclk_io_num = display->clk,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
        .max_transfer_sz = BUFFER_BYTES,
    };
    ESP_ERROR_CHECK(spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO));
    bool always_selected = display->cs == BOARD_NO_PIN;
    const esp_lcd_panel_io_spi_config_t io = {
        .cs_gpio_num = display->cs,
        .dc_gpio_num = display->dc,
        .spi_mode = always_selected ? 3 : 0,
        .pclk_hz = display->clock_mhz * 1000 * 1000,
        .trans_queue_depth = 4,
        .on_color_trans_done = on_pixels_sent,
        .lcd_cmd_bits = 8,
        .lcd_param_bits = 8,
    };
    ESP_ERROR_CHECK(esp_lcd_new_panel_io_spi((esp_lcd_spi_bus_handle_t)SPI2_HOST, &io, &lcd));

    if (always_selected) {
        send_command(0x00, NULL, 0);
    }
    if (display->reset != BOARD_NO_PIN) {
        set_output(display->reset, 0);
        vTaskDelay(pdMS_TO_TICKS(10));
        gpio_set_level(display->reset, 1);
        vTaskDelay(pdMS_TO_TICKS(120));
    }
    send_command(LCD_SWRESET, NULL, 0);
    vTaskDelay(pdMS_TO_TICKS(150));
    send_command(LCD_SLPOUT, NULL, 0);
    vTaskDelay(pdMS_TO_TICKS(120));
    if (display->driver == DISPLAY_ST7789) {
        send_start_sequence(START_ST7789, sizeof(START_ST7789) / sizeof(START_ST7789[0]));
    } else {
        send_start_sequence(START_ST7735, sizeof(START_ST7735) / sizeof(START_ST7735[0]));
    }
    area = screen_fit(display->width, display->height);
    if (area.width < display->width || area.height < display->height) {
        clear_lcd();
    }
}

static uint32_t draw_lines(const screen_t *screen, int top, int count)
{
    uint32_t sum = 2166136261u;
    for (int i = 0; i < count; i++) {
        screen_draw_line(screen, area.scale, top + i, pixels + i * area.width * 2);
    }
    for (int i = 0; i < count * area.width * 2; i++) {
        sum = (sum ^ pixels[i]) * 16777619u;
    }
    return sum;
}

static void draw_changes(const screen_t *next)
{
    static screen_t shown;
    static uint32_t sums[SCREEN_HEIGHT * SCREEN_MAX_SCALE];
    static bool lit;
    if (lit && memcmp(&shown, next, sizeof(shown)) == 0) {
        return;
    }
    int step = BUFFER_BYTES / 2 / area.width;
    for (int top = 0, part = 0; top < area.height; top += step, part++) {
        int count = area.height - top < step ? area.height - top : step;
        uint32_t sum = draw_lines(next, top, count);
        if (lit && sum == sums[part]) {
            continue;
        }
        sums[part] = sum;
        send_pixels(area.x, area.y + top, area.width, count);
    }
    shown = *next;
    if (!lit && display->backlight != BOARD_NO_PIN) {
        gpio_set_level(display->backlight, display->backlight_on);
    }
    lit = true;
}

static void start_led(void)
{
    if (led->type == LED_APA102) {
        set_output(led->data, 0);
        set_output(led->clock, 0);
    } else if (led->type == LED_WS2812) {
        const rmt_tx_channel_config_t channel = {
            .gpio_num = led->data,
            .clk_src = RMT_CLK_SRC_DEFAULT,
            .resolution_hz = WS2812_TICKS_PER_US * 1000 * 1000,
            .mem_block_symbols = SOC_RMT_MEM_WORDS_PER_CHANNEL,
            .trans_queue_depth = 1,
        };
        ESP_ERROR_CHECK(rmt_new_tx_channel(&channel, &ws2812));
        const rmt_bytes_encoder_config_t encoder = {
            .bit0 = {.level0 = 1, .duration0 = 3, .level1 = 0, .duration1 = 9},
            .bit1 = {.level0 = 1, .duration0 = 9, .level1 = 0, .duration1 = 3},
            .flags.msb_first = true,
        };
        ESP_ERROR_CHECK(rmt_new_bytes_encoder(&encoder, &ws2812_encoder));
        ESP_ERROR_CHECK(rmt_enable(ws2812));
    }
}

static void send_apa102_byte(uint8_t value)
{
    for (int bit = 7; bit >= 0; bit--) {
        gpio_set_level(led->data, value >> bit & 1);
        ets_delay_us(1);
        gpio_set_level(led->clock, 1);
        ets_delay_us(1);
        gpio_set_level(led->clock, 0);
    }
}

static void set_apa102(led_color_t color)
{
    const uint8_t frame[] = {0,          0,           0,         0,    0xe0 | LED_BRIGHTNESS, color.blue,
                             color.green, color.red, 0xff, 0xff, 0xff, 0xff};
    for (size_t i = 0; i < sizeof(frame); i++) {
        send_apa102_byte(frame[i]);
    }
}

static void set_ws2812(led_color_t color)
{
    static uint8_t frame[3];
    frame[0] = color.green * LED_BRIGHTNESS / 31;
    frame[1] = color.red * LED_BRIGHTNESS / 31;
    frame[2] = color.blue * LED_BRIGHTNESS / 31;
    const rmt_transmit_config_t once = {.flags.queue_nonblocking = true};
    rmt_transmit(ws2812, ws2812_encoder, frame, sizeof(frame), &once);
}

void display_device_status(screen_t *screen, led_color_t *color)
{
    setup_status_t setup;
    bool locked;
    if (device_input_activity() == INPUT_NONE && card_setup_showing(&setup, &locked)) {
        if (locked) {
            screen_compose_card_lock(screen);
            *color = (led_color_t){160, 100, 0};
        } else {
            screen_compose_setup(&setup, device_firmware_version(), screen);
            *color = screen_setup_led(&setup);
        }
        return;
    }
    control_network_t network;
    net_get(&network);
    const screen_status_t status = {
        .os = device_os(),
        .layout = device_layout(),
        .firmware = device_firmware_version(),
        .device_name = ble_device_name(),
        .ble = ble_state(),
        .pairing_open = ble_pairing_open(),
        .forget_countdown = ble_forget_countdown(),
        .forgotten = ble_forgotten(),
        .agent_connected = bridge_agent_connected(),
        .app_attached = bridge_app_attached(),
        .network_enabled = network.enabled,
        .network_state = network.state,
        .network_name = network.ssid,
        .sd_present = storage_present(),
        .agents_missing = storage_agents_missing(),
        .msc_image = storage_image(),
        .boot_mode = storage_boot_mode(),
        .boot_is_disc = storage_is_disc(),
        .input = device_input_activity(),
    };
    screen_compose(&status, screen);
    *color = screen_led(&status);
}

static void display_task(void *argument)
{
    while (true) {
        static screen_t screen;
        led_color_t color;
        source(&screen, &color);
        if (xTaskGetTickCount() < pdMS_TO_TICKS(SPLASH_MS)) {
            screen_compose_splash(device_firmware_version(), &screen);
        }
        if (display->driver != DISPLAY_NONE) {
            draw_changes(&screen);
        }
        if (led->type == LED_APA102) {
            set_apa102(color);
        } else if (led->type == LED_WS2812) {
            set_ws2812(color);
        }
        vTaskDelay(pdMS_TO_TICKS(REFRESH_MS));
    }
}

void display_start(const board_display_t *board_display, const board_led_t *board_led, display_source_t new_source)
{
    display = board_display;
    led = board_led;
    source = new_source;
    if (display->driver != DISPLAY_NONE && display->backlight != BOARD_NO_PIN) {
        set_output(display->backlight, !display->backlight_on);
    }
    start_led();
    if (display->driver != DISPLAY_NONE) {
        start_lcd();
    }
    if (display->driver == DISPLAY_NONE && led->type == LED_NONE) {
        return;
    }
    static StaticTask_t tcb;
    static StackType_t stack[3584];
    xTaskCreateStaticPinnedToCore(display_task, "display", sizeof(stack), NULL, 5, stack, &tcb, 1);
}
