#pragma once

#include "json.h"
#include "device_types.h"
#include "keys.h"
#include "pointing.h"

/* Turns one control request into calls on the device, and their outcome into
 * the reply. */

#define PAYLOAD_ID_SIZE 32
#define PAYLOAD_NAME_SIZE 48
#define CONTROL_MAX_PAYLOADS 16

typedef struct {
    char id[PAYLOAD_ID_SIZE];
    char name[PAYLOAD_NAME_SIZE];
    os_mode_t os;
} payload_info_t;

typedef struct {
    os_mode_t os;
    keyboard_layout_t layout;
    bool agent_connected;
    bool sd_present;
    const char *msc_image;
    const char *firmware;
} control_status_t;

/* Functions that can fail return NULL on success, or the error text. */
typedef struct {
    void *context;
    void (*get_status)(void *context, control_status_t *status);
    size_t (*list_payloads)(void *context, payload_info_t *payloads, size_t capacity);
    void (*set_mode)(void *context, os_mode_t os);
    void (*set_layout)(void *context, keyboard_layout_t layout);
    const char *(*fire_payload)(void *context, const char *id);
    const char *(*type_text)(void *context, const char *text);
    const char *(*press_keys)(void *context, const key_chord_t *chord);
    const char *(*move_mouse)(void *context, const mouse_input_t *input);
    const char *(*move_pointer)(void *context, const pointer_input_t *input);
    const char *(*set_msc_image)(void *context, const char *name);
} control_operations_t;

typedef struct {
    control_operations_t operations;
    json_t json;
    payload_info_t payloads[CONTROL_MAX_PAYLOADS];
} control_t;

/* `request` is modified. Returns the length of the reply, which is always one
 * complete JSON object. */
size_t control_handle(control_t *control, char *request, size_t length, char *reply, size_t capacity);
