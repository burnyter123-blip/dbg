#pragma once

#include "board.h"
#include "control.h"
#include "screen.h"

/* Before device_operations() is used. */
void device_set_board(const board_t *board);

/* The control methods as the hardware carries them out. */
control_operations_t device_operations(void);

/* Lets go of everything an app that has left was still holding down. */
void device_release_inputs(void);

const char *device_firmware_version(void);
os_mode_t device_os(void);
keyboard_layout_t device_layout(void);
/* What the device does to the PC's keyboard or mouse now, or did within the
 * last second, so that even a single key press can be seen on the screen. */
input_activity_t device_input_activity(void);
