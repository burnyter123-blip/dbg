#pragma once

#include "bridge.h"
#include "screen.h"

void ble_start(int button_gpio);

void ble_get_status(screen_status_t *status);

size_t ble_max_payload(void);
bool ble_notify(channel_t channel, const uint8_t *data, size_t length);
bool ble_answer_write(void);
void ble_disconnect(const char *reason);
