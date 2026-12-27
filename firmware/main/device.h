#pragma once

#include "board.h"
#include "control.h"
#include "screen.h"

void device_set_board(const board_t *board);

control_operations_t device_operations(void);

void device_release_inputs(void);

const char *device_firmware_version(void);
os_mode_t device_os(void);
void device_recall_layout(void);
const char *device_layout(void);
input_activity_t device_input_activity(void);
