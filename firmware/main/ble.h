#pragma once

#include "bridge.h"
#include "screen.h"

void ble_start(int button_gpio);

/* "rdbg-XXXX", and what the screen shows about the link. */
const char *ble_device_name(void);
ble_state_t ble_state(void);
/* Whether a new device can pair now. */
bool ble_pairing_open(void);
/* Seconds until the button makes the dongle forget all paired devices, or zero,
 * and whether it has just done so. */
uint8_t ble_forget_countdown(void);
bool ble_forgotten(void);

/* The most bytes one notification can carry now. */
size_t ble_max_payload(void);
/* False if there is no buffer for it at the moment; try again later. */
bool ble_notify(bridge_channel_t channel, const uint8_t *data, size_t length);
/* Sends the answer the bridge held back. False if it has to be tried again. */
bool ble_answer_write(void);
void ble_disconnect(const char *reason);
