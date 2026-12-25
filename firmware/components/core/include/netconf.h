#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define NETCONF_TEXT_SIZE 16

typedef struct {
    uint32_t address;
    uint8_t prefix;
    bool dhcp;
    uint32_t dns;
} netconf_t;

extern const netconf_t NETCONF_DEFAULT;

bool netconf_parse(const char *text, uint32_t *address);
void netconf_format(uint32_t address, char text[NETCONF_TEXT_SIZE]);
uint32_t netconf_mask(uint8_t prefix);
const char *netconf_check(const netconf_t *settings);
bool netconf_overlaps(const netconf_t *settings, uint32_t other, uint32_t other_mask);
