#pragma once

#include <stdbool.h>
#include <stdint.h>

/* The PC sees two devices, so only one of them may hold buttons at a time. */
typedef struct {
    int16_t dx;
    int16_t dy;
    int8_t wheel;
    uint8_t buttons;
} mouse_input_t;

#define POINTER_MAXIMUM 32767

typedef struct {
    uint16_t x;
    uint16_t y;
    int8_t wheel;
    uint8_t buttons;
} pointer_input_t;

typedef struct {
    const char *(*send_mouse)(const mouse_input_t *input);
    const char *(*send_pointer)(const pointer_input_t *input);
    uint8_t mouse_buttons;
    uint8_t pointer_buttons;
    uint16_t pointer_x;
    uint16_t pointer_y;
} pointing_t;

const char *pointing_move_mouse(pointing_t *pointing, const mouse_input_t *input);
const char *pointing_move_pointer(pointing_t *pointing, const pointer_input_t *input);
bool pointing_holds_buttons(const pointing_t *pointing);
void pointing_release(pointing_t *pointing);
