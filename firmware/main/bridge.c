#include "bridge.h"

#include "ble.h"
#include "control.h"
#include "device.h"
#include "esp_check.h"
#include "esp_timer.h"
#include "frame.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "link.h"
#include "uplink.h"
#include "usb.h"
#include <assert.h>
#include <string.h>

#define CONTROL_BUFFER_SIZE 1024
#define EVENT_SIZE 256
#define CONGESTED_WAIT_MS 2

typedef enum {
    ANSWER_NONE,
    ANSWER_CONTROL,
    ANSWER_DATA,
} owed_answer_t;

static StaticSemaphore_t lock_storage;
static SemaphoreHandle_t lock;

/* Protected by the lock. */
static link_t link_state;
static uplink_t uplink;
static ring_t requests;
static uint8_t requests_storage[CONTROL_BUFFER_SIZE];
/* ATT allows one unanswered write at a time, so one value is enough. */
static owed_answer_t owed_answer;

/* Used by the control task only. */
static frame_reader_t reader;
static control_t control;
static char reply[FRAME_MAX_PAYLOAD + 1];
static char queued_event[EVENT_SIZE];
static uint32_t request_connection;

static TaskHandle_t uplink_task_handle;
static TaskHandle_t control_task_handle;

static void take(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
}

static void give(void)
{
    xSemaphoreGive(lock);
}

static uint32_t now_ms(void)
{
    return (uint32_t)(esp_timer_get_time() / 1000);
}

static bool may_write_control(void)
{
    return ring_free(&requests) >= LINK_MAX_WRITE;
}

bridge_write_result_t bridge_app_write(bridge_channel_t channel, const uint8_t *data, size_t length)
{
    bridge_write_result_t result = BRIDGE_ACCEPTED;
    take();
    if (channel == BRIDGE_DATA) {
        if (!link_app_write(&link_state, data, length)) {
            result = BRIDGE_NO_ROOM;
        } else if (!link_app_may_write(&link_state)) {
            owed_answer = ANSWER_DATA;
            result = BRIDGE_ACCEPTED_ANSWER_LATER;
        }
    } else if (length > ring_free(&requests)) {
        result = BRIDGE_NO_ROOM;
    } else {
        ring_write(&requests, data, length);
        if (!may_write_control()) {
            owed_answer = ANSWER_CONTROL;
            result = BRIDGE_ACCEPTED_ANSWER_LATER;
        }
    }
    give();
    if (channel == BRIDGE_DATA) {
        usb_wake();
    } else {
        xTaskNotifyGive(control_task_handle);
    }
    return result;
}

void bridge_app_subscribed(bridge_channel_t channel, bool subscribed)
{
    take();
    if (channel == BRIDGE_DATA) {
        link_set_app(&link_state, subscribed);
    } else {
        uplink_set_control(&uplink, subscribed);
    }
    give();
    usb_wake();
    xTaskNotifyGive(uplink_task_handle);
}

void bridge_app_disconnected(void)
{
    take();
    if (link_state.app_subscribed) {
        link_set_app(&link_state, false);
    }
    uplink_disconnected(&uplink);
    ring_clear(&requests);
    owed_answer = ANSWER_NONE;
    give();
    usb_wake();
    xTaskNotifyGive(control_task_handle);
}

void bridge_set_dtr(bool dtr, bool endpoint_busy)
{
    take();
    bool changed = dtr != link_state.dtr;
    link_set_dtr(&link_state, dtr, endpoint_busy, now_ms());
    link_poll(&link_state, endpoint_busy, now_ms());
    give();
    if (changed) {
        xTaskNotifyGive(uplink_task_handle);
    }
}

size_t bridge_agent_room(void)
{
    take();
    size_t room = link_agent_room(&link_state);
    give();
    return room;
}

void bridge_agent_write(const uint8_t *data, size_t length)
{
    take();
    link_agent_write(&link_state, data, length);
    give();
    xTaskNotifyGive(uplink_task_handle);
}

size_t bridge_agent_read(uint8_t *data, size_t length, bool transmitter_idle, uint32_t *generation)
{
    take();
    size_t count = link_agent_read(&link_state, data, length, transmitter_idle, now_ms());
    *generation = link_state.generation;
    bool answer_due = owed_answer == ANSWER_DATA && link_app_may_write(&link_state);
    give();
    if (answer_due) {
        xTaskNotifyGive(uplink_task_handle);
    }
    return count;
}

bool bridge_agent_connected(void)
{
    take();
    bool connected = link_state.dtr;
    give();
    return connected;
}

bool bridge_app_attached(void)
{
    take();
    bool attached = link_state.app_subscribed;
    give();
    return attached;
}

static void answer_owed_write(void)
{
    take();
    bool due = (owed_answer == ANSWER_DATA && link_app_may_write(&link_state)) ||
               (owed_answer == ANSWER_CONTROL && may_write_control());
    owed_answer_t answer = owed_answer;
    uint32_t connection = uplink.connection;
    if (due) {
        owed_answer = ANSWER_NONE;
    }
    give();
    if (due && !ble_answer_write()) {
        take();
        if (connection == uplink.connection) {
            owed_answer = answer;
        }
        give();
    }
}

static void send_chunk(const uplink_chunk_t *chunk)
{
    while (true) {
        answer_owed_write();
        take();
        bool current = uplink_is_current(&uplink, &link_state, chunk);
        give();
        bridge_channel_t channel = chunk->channel == UPLINK_DATA ? BRIDGE_DATA : BRIDGE_CONTROL;
        if (!current || ble_notify(channel, chunk->data, chunk->length)) {
            return;
        }
        vTaskDelay(pdMS_TO_TICKS(CONGESTED_WAIT_MS));
    }
}

static void uplink_task(void *argument)
{
    static uplink_chunk_t chunk;
    while (true) {
        answer_owed_write();
        size_t max_length = ble_max_payload();
        take();
        bool available = uplink_next(&uplink, &link_state, max_length, &chunk);
        bool answer_waiting = owed_answer != ANSWER_NONE;
        give();
        if (!available) {
            ulTaskNotifyTake(pdTRUE, answer_waiting ? pdMS_TO_TICKS(20) : portMAX_DELAY);
            continue;
        }
        if (chunk.channel == UPLINK_DATA) {
            usb_wake();
        } else {
            xTaskNotifyGive(control_task_handle);
        }
        send_chunk(&chunk);
    }
}

bool bridge_request_alive(void)
{
    take();
    bool alive = request_connection == uplink.connection;
    give();
    return alive;
}

void bridge_queue_event(const char *json)
{
    size_t length = strlcpy(queued_event, json, sizeof(queued_event));
    assert(length < sizeof(queued_event));
}

/* Waits until the previous message is on its way. */
static void submit(const char *json, size_t length)
{
    while (bridge_request_alive()) {
        take();
        bool submitted = request_connection == uplink.connection && uplink_can_submit(&uplink);
        if (submitted) {
            uplink_submit(&uplink, json, length);
        }
        give();
        if (submitted) {
            xTaskNotifyGive(uplink_task_handle);
            return;
        }
        ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(20));
    }
}

static void handle_request(void)
{
    queued_event[0] = '\0';
    size_t length = control_handle(&control, reader.payload, reader.length, reply, sizeof(reply));
    submit(reply, length);
    if (queued_event[0] != '\0') {
        submit(queued_event, strlen(queued_event));
    }
}

static void control_task(void *argument)
{
    uint8_t piece[128];
    while (true) {
        take();
        if (request_connection != uplink.connection) {
            request_connection = uplink.connection;
            frame_reader_reset(&reader);
            give();
            device_release_inputs();
            continue;
        }
        size_t wanted = frame_reader_wanted(&reader);
        size_t length = ring_read(&requests, piece, wanted < sizeof(piece) ? wanted : sizeof(piece));
        give();
        if (length == 0) {
            ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
            continue;
        }
        xTaskNotifyGive(uplink_task_handle);
        switch (frame_reader_feed(&reader, piece, length)) {
        case FRAME_INCOMPLETE:
            break;
        case FRAME_COMPLETE:
            handle_request();
            frame_reader_reset(&reader);
            break;
        case FRAME_INVALID:
            ble_disconnect("invalid control message length");
            /* What follows could be mistaken for a request. */
            while (bridge_request_alive()) {
                vTaskDelay(pdMS_TO_TICKS(CONGESTED_WAIT_MS));
            }
            break;
        }
    }
}

void bridge_init(void)
{
    lock = xSemaphoreCreateMutexStatic(&lock_storage);
    link_init(&link_state);
    uplink_init(&uplink);
    ring_init(&requests, requests_storage, sizeof(requests_storage));
    control.operations = device_operations();
}

void bridge_start(void)
{
    static StaticTask_t uplink_tcb, control_tcb;
    static StackType_t uplink_stack[4096], control_stack[8192];
    uplink_task_handle = xTaskCreateStaticPinnedToCore(uplink_task, "uplink", sizeof(uplink_stack), NULL, 6,
                                                       uplink_stack, &uplink_tcb, 1);
    control_task_handle = xTaskCreateStaticPinnedToCore(control_task, "control", sizeof(control_stack), NULL, 4,
                                                        control_stack, &control_tcb, 1);
}
