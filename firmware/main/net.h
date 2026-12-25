#pragma once

#include "control.h"

void net_init(void);
void net_get(control_network_t *network);
const char *net_set(const control_network_change_t *change);
const char *net_scan(control_wifi_t *found, int capacity, int *count);
const char *net_join(const char *ssid, const char *password);
const char *net_forget(const char *ssid);
void net_forget_all(void);
bool net_enabled(void);
