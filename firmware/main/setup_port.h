#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * The serial port of the card setup. A task moves the bytes between USB and two
 * buffers, so the browser goes on sending while the card is being written.
 */

void setup_port_start(void);
/* Before a restart, or the PC would not notice that another device comes. */
void setup_port_stop(void);
/* The PC has opened or closed the port. Called in the USB task. */
void setup_port_set_open(bool open);

/* Waits until the port is opened. All that belonged to the connection before is
 * gone then. */
void setup_port_accept(void);
/* Still the accepted connection. */
bool setup_port_connected(void);
/* Waits for some bytes. Zero if the connection has ended. */
size_t setup_port_receive(uint8_t *data, size_t capacity);
/* Waits until there is room for all, or the connection has ended. */
void setup_port_send(const uint8_t *data, size_t length);
