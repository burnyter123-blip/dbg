#include "setup_port.h"

#include "freertos/FreeRTOS.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "tusb.h"
#include <assert.h>
#include <stdatomic.h>

#define RECEIVE_BUFFER (4 * 1024)
#define SEND_BUFFER 2048
#define WAIT_MS 50

static StreamBufferHandle_t received, to_send;
static _Atomic uint32_t opened;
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

void setup_port_move(void)
{
    static uint8_t buffer[512];
    size_t length;
    if ((opened & 1) == 0 || !setup_port_connected()) {
        return;
    }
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

bool setup_port_start(void)
{
    received = xStreamBufferCreate(RECEIVE_BUFFER, 1);
    to_send = xStreamBufferCreate(SEND_BUFFER, 1);
    if (received == NULL || to_send == NULL) {
        setup_port_stop();
        return false;
    }
    return true;
}

void setup_port_stop(void)
{
    if (received != NULL) {
        vStreamBufferDelete(received);
    }
    if (to_send != NULL) {
        vStreamBufferDelete(to_send);
    }
    received = to_send = NULL;
}
