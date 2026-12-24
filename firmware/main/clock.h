#pragma once

#include "esp_timer.h"
#include <stdint.h>

/* Milliseconds since the start. Wraps around after 49 days. */
static inline uint32_t now_ms(void)
{
    return (uint32_t)(esp_timer_get_time() / 1000);
}
