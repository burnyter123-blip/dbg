#pragma once

#include "control.h"
#include <stdbool.h>

void usb_start(void);
/* Only the controller, for the task that then calls tud_task_ext(). */
void usb_start_controller(void);
/* The bridge has bytes for the agent, or room for more from it. */
void usb_wake(void);
/* Reconnects to the PC if the drive has entered or left the boot mode, in which
 * the device has no serial port. */
void usb_apply_mode(void);

/* Keyboard, mouse and absolute pointer. All wait until the PC has taken the
 * previous report and return NULL, or why the PC does not take input. */
const char *usb_keyboard_report(uint8_t modifiers, const uint8_t usages[KEYS_PER_REPORT]);
const char *usb_mouse_report(const mouse_input_t *input);
const char *usb_pointer_report(const pointer_input_t *input);
/* The lock LEDs as last set by the PC. */
uint8_t usb_keyboard_leds(void);
