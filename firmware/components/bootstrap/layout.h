#pragma once

#include "bootstrap.h"

/* Keyboard layout tables: layouts/de.txt and layouts/us.txt on the SD card,
 * which explain their own format. */

void layout_init(const char *sd_root);
const char *layout_character(uint32_t character, keyboard_layout_t layout,
                             keystroke_t strokes[BOOTSTRAP_MAX_STROKES], size_t *count);
