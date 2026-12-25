#pragma once

#include "bridge.h"
#include "screen.h"

void ble_start(int button_gpio);

const char *ble_device_name(void);
ble_state_t ble_state(void);
bool ble_pairing_open(void);
uint8_t ble_forget_countdown(void);
bool ble_forgotten(void);

size_t ble_max_payload(void);
bool ble_notify(bridge_channel_t channel, const uint8_t *data, size_t length);
bool ble_answer_write(void);
void ble_disconnect(const char *reason);
