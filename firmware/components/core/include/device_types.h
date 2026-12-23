#pragma once

typedef enum {
    OS_WINDOWS,
    OS_LINUX,
} os_mode_t;

typedef enum {
    LAYOUT_DE,
    LAYOUT_US,
} keyboard_layout_t;

/* Names as they appear in control messages. */
const char *os_name(os_mode_t os);
const char *layout_name(keyboard_layout_t layout);
