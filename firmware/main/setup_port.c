#include "setup_port.h"

#include "freertos/FreeRTOS.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "tusb.h"
#include "usb.h"
#include "usb_descriptors.h"
#include <assert.h>
#include <stdatomic.h>

/* Covers most pauses of a card. During longer ones the PC waits. */
#define RECEIVE_BUFFER (64 * 1024)
#define SEND_BUFFER 2048
#define TASK_PERIOD_MS 5
#define WAIT_MS 50
#define DISCONNECTED_MS 500
#define TASK_STACK 4096

static StreamBufferHandle_t received, to_send;
/* Odd while the port is open. Only the USB task changes it. */
static _Atomic uint32_t opened;
/* The value of `opened` that is being served. The USB task leaves the buffers
 * alone while it is another one, so they can be emptied. */
static _Atomic uint32_t accepted;

bool setup_port_connected(void)
{
    return opened == accepted;
}

void setup_port_set_open(bool open)
{
    if ((opened & 1) != open) {
        opened++;
    }
}

void setup_port_accept(void)
{
    uint32_t connection;
    while (((connection = opened) & 1) == 0) {
        vTaskDelay(pdMS_TO_TICKS(WAIT_MS));
    }
    xStreamBufferReset(received);
    xStreamBufferReset(to_send);
    accepted = connection;
}

size_t setup_port_receive(uint8_t *data, size_t capacity)
{
    while (setup_port_connected()) {
        size_t length = xStreamBufferReceive(received, data, capacity, pdMS_TO_TICKS(WAIT_MS));
        if (length > 0) {
            return length;
        }
    }
    return 0;
}

void setup_port_send(const uint8_t *data, size_t length)
{
    while (length > 0 && setup_port_connected()) {
        size_t sent = xStreamBufferSend(to_send, data, length, pdMS_TO_TICKS(WAIT_MS));
        data += sent;
        length -= sent;
    }
}

static void move_bytes(void)
{
    static uint8_t buffer[512];
    size_t length;
    while ((length = TU_MIN(xStreamBufferSpacesAvailable(received), sizeof(buffer))) > 0 &&
           (length = tud_cdc_read(buffer, length)) > 0) {
        xStreamBufferSend(received, buffer, length, 0);
    }
    while ((length = TU_MIN(tud_cdc_write_available(), sizeof(buffer))) > 0 &&
           (length = xStreamBufferReceive(to_send, buffer, length, 0)) > 0) {
        tud_cdc_write(buffer, length);
    }
    tud_cdc_write_flush();
}

static void port_task(void *argument)
{
    usb_start_controller();
    while (true) {
        tud_task_ext(TASK_PERIOD_MS, false);
        /* A bus reset clears DTR without a callback. */
        setup_port_set_open(tud_mounted() && (tud_cdc_get_line_state() & 1));
        if ((opened & 1) != 0 && setup_port_connected()) {
            move_bytes();
        }
    }
}

void setup_port_start(void)
{
    received = xStreamBufferCreate(RECEIVE_BUFFER, 1);
    to_send = xStreamBufferCreate(SEND_BUFFER, 1);
    assert(received != NULL && to_send != NULL);
    usb_descriptors_init();
    usb_descriptors_set_mode(USB_MODE_CARD_SETUP);
    BaseType_t created = xTaskCreatePinnedToCore(port_task, "usb", TASK_STACK, NULL, 7, NULL, 1);
    assert(created == pdPASS);
}

void setup_port_stop(void)
{
    tud_disconnect();
    vTaskDelay(pdMS_TO_TICKS(DISCONNECTED_MS));
}
