#include "display.h"

#include "ble.h"
#include "bridge.h"
#include "device.h"
#include "driver/gpio.h"
#include "driver/spi_master.h"
#include "esp_attr.h"
#include "esp_check.h"
#include "esp_lcd_panel_io.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "rom/ets_sys.h"
#include "screen.h"
#include "storage.h"
#include <string.h>

/*
 * Pins, offsets, orientation and the start sequence are LILYGO's, from
 * examples/lcd in github.com/Xinyuan-LilyGO/T-Dongle-S3 (MIT License).
 */
#define PIN_LCD_RESET 1
#define PIN_LCD_DC 2
#define PIN_LCD_MOSI 3
#define PIN_LCD_CS 4
#define PIN_LCD_CLK 5
#define PIN_LCD_BACKLIGHT 38
#define BACKLIGHT_ON 0
#define PIN_LED_DATA 40
#define PIN_LED_CLOCK 39

#define LCD_CLOCK_HZ (40 * 1000 * 1000)
#define LCD_OFFSET_X 1
#define LCD_OFFSET_Y 26

#define ST7735_SWRESET 0x01
#define ST7735_SLPOUT 0x11
#define ST7735_CASET 0x2a
#define ST7735_RASET 0x2b
#define ST7735_RAMWR 0x2c
#define ST7735_MADCTL 0x36
/* Blue-green-red order, X and Y swapped, Y mirrored. */
#define MADCTL_LANDSCAPE (0x08 | 0x20 | 0x80)

#define ROW_BYTES (SCREEN_WIDTH * SCREEN_ROW_HEIGHT * 2)
#define REFRESH_MS 50
/* Out of 31. */
#define LED_BRIGHTNESS 6

typedef struct {
    uint8_t command;
    uint8_t length;
    uint8_t data[16];
} lcd_command_t;

static const lcd_command_t START_SEQUENCE[] = {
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
    {0x21, 0, {0}}, /* inverted colors */
    {0x3a, 1, {0x05}}, /* 16 bits per pixel */
    {0xe0, 16, {0x10, 0x0e, 0x02, 0x03, 0x0e, 0x07, 0x02, 0x07, 0x0a, 0x12, 0x27, 0x37, 0x00, 0x0d, 0x0e, 0x10}},
    {0xe1, 16, {0x10, 0x0e, 0x03, 0x03, 0x0f, 0x06, 0x02, 0x08, 0x0a, 0x13, 0x26, 0x36, 0x00, 0x0d, 0x0e, 0x10}},
    {ST7735_MADCTL, 1, {MADCTL_LANDSCAPE}},
    {0x13, 0, {0}}, /* normal mode */
    {0x29, 0, {0}}, /* display on */
};

static esp_lcd_panel_io_handle_t lcd;
static SemaphoreHandle_t row_sent;
static DMA_ATTR uint8_t pixels[ROW_BYTES];

static void send_command(uint8_t command, const uint8_t *data, size_t length)
{
    ESP_ERROR_CHECK(esp_lcd_panel_io_tx_param(lcd, command, data, length));
}

static bool IRAM_ATTR on_row_sent(esp_lcd_panel_io_handle_t io, esp_lcd_panel_io_event_data_t *event, void *context)
{
    BaseType_t woken = pdFALSE;
    xSemaphoreGiveFromISR(row_sent, &woken);
    return woken == pdTRUE;
}

static void set_output(int pin, int level)
{
    ESP_ERROR_CHECK(gpio_reset_pin(pin));
    ESP_ERROR_CHECK(gpio_set_level(pin, level));
    ESP_ERROR_CHECK(gpio_set_direction(pin, GPIO_MODE_OUTPUT));
}

static void start_lcd(void)
{
    row_sent = xSemaphoreCreateBinary();
    const spi_bus_config_t bus = {
        .mosi_io_num = PIN_LCD_MOSI,
        .miso_io_num = -1,
        .sclk_io_num = PIN_LCD_CLK,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
        .max_transfer_sz = ROW_BYTES,
    };
    ESP_ERROR_CHECK(spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO));
    const esp_lcd_panel_io_spi_config_t io = {
        .cs_gpio_num = PIN_LCD_CS,
        .dc_gpio_num = PIN_LCD_DC,
        .spi_mode = 0,
        .pclk_hz = LCD_CLOCK_HZ,
        .trans_queue_depth = 4,
        .on_color_trans_done = on_row_sent,
        .lcd_cmd_bits = 8,
        .lcd_param_bits = 8,
    };
    ESP_ERROR_CHECK(esp_lcd_new_panel_io_spi((esp_lcd_spi_bus_handle_t)SPI2_HOST, &io, &lcd));

    set_output(PIN_LCD_RESET, 0);
    vTaskDelay(pdMS_TO_TICKS(10));
    gpio_set_level(PIN_LCD_RESET, 1);
    vTaskDelay(pdMS_TO_TICKS(120));
    send_command(ST7735_SWRESET, NULL, 0);
    vTaskDelay(pdMS_TO_TICKS(150));
    send_command(ST7735_SLPOUT, NULL, 0);
    vTaskDelay(pdMS_TO_TICKS(120));
    for (size_t i = 0; i < sizeof(START_SEQUENCE) / sizeof(START_SEQUENCE[0]); i++) {
        send_command(START_SEQUENCE[i].command, START_SEQUENCE[i].data, START_SEQUENCE[i].length);
    }
}

static void send_window(uint8_t command, int first, int last)
{
    send_command(command, (const uint8_t[]){first >> 8, first & 0xff, last >> 8, last & 0xff}, 4);
}

static void draw_row(const screen_t *screen, int row)
{
    screen_draw_row(screen, row, pixels);
    int top = LCD_OFFSET_Y + row * SCREEN_ROW_HEIGHT;
    send_window(ST7735_CASET, LCD_OFFSET_X, LCD_OFFSET_X + SCREEN_WIDTH - 1);
    send_window(ST7735_RASET, top, top + SCREEN_ROW_HEIGHT - 1);
    ESP_ERROR_CHECK(esp_lcd_panel_io_tx_color(lcd, ST7735_RAMWR, pixels, ROW_BYTES));
    xSemaphoreTake(row_sent, portMAX_DELAY);
}

static void send_led_byte(uint8_t value)
{
    for (int bit = 7; bit >= 0; bit--) {
        gpio_set_level(PIN_LED_DATA, value >> bit & 1);
        ets_delay_us(1);
        gpio_set_level(PIN_LED_CLOCK, 1);
        ets_delay_us(1);
        gpio_set_level(PIN_LED_CLOCK, 0);
    }
}

static void set_led(led_color_t color)
{
    const uint8_t frame[] = {0,          0,           0,         0,    0xe0 | LED_BRIGHTNESS, color.blue,
                             color.green, color.red, 0xff, 0xff, 0xff, 0xff};
    for (size_t i = 0; i < sizeof(frame); i++) {
        send_led_byte(frame[i]);
    }
}

static screen_status_t read_status(void)
{
    return (screen_status_t){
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
        .sd_present = storage_present(),
        .volume_label_wrong = storage_label_wrong(),
        .msc_image = storage_image(),
        .boot_mode = storage_boot_mode(),
        .input = device_input_activity(),
    };
}

static void display_task(void *argument)
{
    static screen_t shown, next;
    bool first = true;
    while (true) {
        screen_status_t status = read_status();
        screen_compose(&status, &next);
        for (int row = 0; row < SCREEN_ROWS; row++) {
            if (first || memcmp(&shown.rows[row], &next.rows[row], sizeof(next.rows[row])) != 0) {
                draw_row(&next, row);
            }
        }
        shown = next;
        if (first) {
            gpio_set_level(PIN_LCD_BACKLIGHT, BACKLIGHT_ON);
            first = false;
        }
        set_led(screen_led(&status));
        vTaskDelay(pdMS_TO_TICKS(REFRESH_MS));
    }
}

void display_start(void)
{
    set_output(PIN_LCD_BACKLIGHT, !BACKLIGHT_ON);
    set_output(PIN_LED_DATA, 0);
    set_output(PIN_LED_CLOCK, 0);
    start_lcd();
    static StaticTask_t tcb;
    static StackType_t stack[3584];
    /* Above the control task, so that typing cannot keep it off the screen. */
    xTaskCreateStaticPinnedToCore(display_task, "display", sizeof(stack), NULL, 5, stack, &tcb, 1);
}
