#pragma once

typedef enum {
    OS_WINDOWS,
    OS_LINUX,
} os_mode_t;

const char *os_name(os_mode_t os);
