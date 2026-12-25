#pragma once

#include "esp_timer.h"
#include <stdint.h>

/* Wraps around after 49 days: compare times by their difference only. */
static inline uint32_t now_ms(void)
{
    return (uint32_t)(esp_timer_get_time() / 1000);
}
