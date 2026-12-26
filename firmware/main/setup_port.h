#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool setup_port_start(void);
void setup_port_stop(void);
void setup_port_set_open(bool open);
void setup_port_move(void);
void setup_port_accept(void);
bool setup_port_connected(void);
size_t setup_port_receive(uint8_t *data, size_t capacity);
void setup_port_send(const uint8_t *data, size_t length);
