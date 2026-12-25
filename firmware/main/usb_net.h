#pragma once

#include "netconf.h"
#include <stdbool.h>
#include <stdint.h>

void usb_net_start(void);
void usb_net_configure(const netconf_t *settings, uint32_t wifi_dns);
void usb_net_uplink(bool is_up);
void usb_net_poll(void);
const uint8_t *usb_net_card_address(void);
