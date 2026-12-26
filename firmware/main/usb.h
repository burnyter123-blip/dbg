#pragma once

#include "control.h"
#include <stdbool.h>

void usb_start(void);
void usb_start_controller(void);
void usb_wake(void);
void usb_apply_mode(void);
void usb_reconnect(void);
void usb_set_net(bool wanted);

const char *usb_keyboard_report(uint8_t modifiers, const uint8_t usages[KEYS_PER_REPORT]);
const char *usb_mouse_report(const mouse_input_t *input);
const char *usb_pointer_report(const pointer_input_t *input);
uint8_t usb_keyboard_leds(void);
