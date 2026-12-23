#pragma once

#include <stdbool.h>
#include <stdint.h>

/* Which buttons the relative mouse and the absolute pointer hold. The PC sees
 * two devices, so only one of them may hold buttons at a time. */

typedef struct {
    int16_t dx;
    int16_t dy;
    int8_t wheel;
    /* 1 left, 2 right, 4 middle. Held until the next mouse or pointer request. */
    uint8_t buttons;
} mouse_input_t;

#define POINTER_MAXIMUM 32767

typedef struct {
    /* 0 to POINTER_MAXIMUM across the whole desktop, from the top left. */
    uint16_t x;
    uint16_t y;
    int8_t wheel;
    /* As in mouse_input_t. */
    uint8_t buttons;
} pointer_input_t;

typedef struct {
    /* Return NULL once the report is on its way, or the error text. */
    const char *(*send_mouse)(const mouse_input_t *input);
    const char *(*send_pointer)(const pointer_input_t *input);
    uint8_t mouse_buttons;
    uint8_t pointer_buttons;
    uint16_t pointer_x;
    uint16_t pointer_y;
} pointing_t;

/* Return NULL on success, or the error text. */
const char *pointing_move_mouse(pointing_t *pointing, const mouse_input_t *input);
const char *pointing_move_pointer(pointing_t *pointing, const pointer_input_t *input);
bool pointing_holds_buttons(const pointing_t *pointing);
void pointing_release(pointing_t *pointing);
