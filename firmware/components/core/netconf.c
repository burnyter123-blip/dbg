#include "netconf.h"

#include <stdio.h>

const netconf_t NETCONF_DEFAULT = {
    .address = (10u << 24) | (87u << 16) | (162u << 8) | 1u,
    .prefix = 24,
    .dhcp = true,
    .dns = 0,
};

bool netconf_parse(const char *text, uint32_t *address)
{
    uint32_t value = 0;
    for (int part = 0; part < 4; part++) {
        if (*text < '0' || *text > '9') {
            return false;
        }
        uint32_t number = 0;
        int digits = 0;
        for (; *text >= '0' && *text <= '9'; text++, digits++) {
            number = number * 10 + (uint32_t)(*text - '0');
            if (digits == 3 || number > 255) {
                return false;
            }
        }
        value = (value << 8) | number;
        if (part < 3 && *text++ != '.') {
            return false;
        }
    }
    *address = value;
    return *text == '\0';
}

void netconf_format(uint32_t address, char text[NETCONF_TEXT_SIZE])
{
    snprintf(text, NETCONF_TEXT_SIZE, "%u.%u.%u.%u", (unsigned)(address >> 24), (unsigned)(address >> 16 & 255),
             (unsigned)(address >> 8 & 255), (unsigned)(address & 255));
}

uint32_t netconf_mask(uint8_t prefix)
{
    return prefix == 0 ? 0 : 0xffffffffu << (32 - prefix);
}

static bool usable(uint32_t address)
{
    uint32_t first = address >> 24;
    return first != 0 && first != 127 && first < 224;
}

const char *netconf_check(const netconf_t *settings)
{
    if (settings->prefix < 8 || settings->prefix > 30) {
        return "the prefix must be from 8 to 30";
    }
    uint32_t mask = netconf_mask(settings->prefix);
    uint32_t host = settings->address & ~mask;
    if (!usable(settings->address) || host == 0 || host == ~mask) {
        return "this address cannot be given to the dongle in such a network";
    }
    if (settings->dns != 0 && !usable(settings->dns)) {
        return "this is not the address of a DNS server";
    }
    return NULL;
}

bool netconf_overlaps(const netconf_t *settings, uint32_t other, uint32_t other_mask)
{
    uint32_t mask = netconf_mask(settings->prefix) & other_mask;
    return (settings->address & mask) == (other & mask);
}
