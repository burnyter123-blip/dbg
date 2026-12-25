#pragma once

#include "json.h"
#include "device_types.h"
#include "keys.h"
#include "pointing.h"

typedef struct {
    os_mode_t os;
    keyboard_layout_t layout;
    bool agent_connected;
    bool sd_present;
    const char *msc_image;
    const char *firmware;
    const char *board;
    const char *board_problem;
} control_status_t;

typedef struct {
    void (*get_status)(control_status_t *status);
    void (*set_mode)(os_mode_t os);
    void (*set_layout)(keyboard_layout_t layout);
    const char *(*fire_payload)(json_t *json, int steps);
    const char *(*type_text)(const char *text);
    const char *(*press_keys)(const key_chord_t *chord);
    const char *(*move_mouse)(const mouse_input_t *input);
    const char *(*move_pointer)(const pointer_input_t *input);
    const char *(*set_msc_image)(const char *name);
} control_operations_t;

typedef struct {
    control_operations_t operations;
    json_t json;
} control_t;

size_t control_handle(control_t *control, char *request, size_t length, char *reply, size_t capacity);
