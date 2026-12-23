#include "utf8.h"

bool utf8_next(const char **text, uint32_t *character)
{
    const uint8_t *bytes = (const uint8_t *)*text;
    int following;
    uint32_t minimum;
    if (bytes[0] < 0x80) {
        *character = bytes[0];
        following = 0;
        minimum = 0;
    } else if ((bytes[0] & 0xe0) == 0xc0) {
        *character = bytes[0] & 0x1f;
        following = 1;
        minimum = 0x80;
    } else if ((bytes[0] & 0xf0) == 0xe0) {
        *character = bytes[0] & 0x0f;
        following = 2;
        minimum = 0x800;
    } else if ((bytes[0] & 0xf8) == 0xf0) {
        *character = bytes[0] & 0x07;
        following = 3;
        minimum = 0x10000;
    } else {
        return false;
    }
    for (int i = 1; i <= following; i++) {
        if ((bytes[i] & 0xc0) != 0x80) {
            return false;
        }
        *character = *character << 6 | (bytes[i] & 0x3f);
    }
    if (*character < minimum || *character > 0x10ffff || (*character >= 0xd800 && *character < 0xe000)) {
        return false;
    }
    *text += following + 1;
    return true;
}
