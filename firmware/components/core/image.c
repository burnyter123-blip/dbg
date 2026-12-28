#include "image.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

bool image_as_parse(const char *text, image_as_t *as)
{
    static const char *const NAMES[] = {[IMAGE_AS_AUTO] = "auto", [IMAGE_AS_DISK] = "disk", [IMAGE_AS_DISC] = "disc"};
    for (size_t i = 0; i < sizeof(NAMES) / sizeof(NAMES[0]); i++) {
        if (strcmp(text, NAMES[i]) == 0) {
            *as = (image_as_t)i;
            return true;
        }
    }
    return false;
}

static bool is_ending(const char *text)
{
    return strcmp(text, ".img") == 0 || strcmp(text, ".iso") == 0;
}

bool image_file_name(const char *name, char file[IMAGE_NAME_SIZE])
{
    size_t stem = 0;
    while (isalnum((unsigned char)name[stem]) || name[stem] == '-' || name[stem] == '_') {
        stem++;
    }
    const char *ending = name[stem] == '\0' ? ".iso" : name + stem;
    if (stem == 0 || stem > IMAGE_STEM_MAX || !is_ending(ending) || (stem == 5 && strncmp(name, "tools", 5) == 0)) {
        return false;
    }
    memcpy(file, name, stem);
    strcpy(file + stem, ending);
    return true;
}

static bool is_disc_file(const char *file)
{
    size_t length = strlen(file);
    return length > 4 && strcmp(file + length - 4, ".iso") == 0;
}

bool image_starts_as_disk(const uint8_t first[IMAGE_SECTOR_SIZE])
{
    if (first[510] != 0x55 || first[511] != 0xaa) {
        return false;
    }
    for (int entry = 0; entry < 4; entry++) {
        if (first[446 + 16 * entry + 4] != 0) {
            return true;
        }
    }
    return false;
}

const char *image_choose(const char *file, bool starts_as_disk, uint64_t size, image_as_t as, bool *as_disc)
{
    bool is_iso = is_disc_file(file);
    *as_disc = as == IMAGE_AS_DISC || (as == IMAGE_AS_AUTO && is_iso && !starts_as_disk);
    if (*as_disc && !is_iso) {
        return "only an .iso file can be a DVD drive";
    }
    uint32_t block = *as_disc ? IMAGE_DISC_BLOCK_SIZE : IMAGE_SECTOR_SIZE;
    if (size < block || size % block != 0) {
        return "the image is empty or cut off";
    }
    if (size / block > UINT32_MAX) {
        return "the image is too large";
    }
    return NULL;
}
