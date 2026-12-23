#pragma once

#include <stdbool.h>

#define ENDPOINT_CDC_NOTIFICATION 0x81
#define ENDPOINT_CDC_OUT 0x02
#define ENDPOINT_CDC_IN 0x82
#define ENDPOINT_MSC_OUT 0x03
#define ENDPOINT_MSC_IN 0x83
#define ENDPOINT_HID_IN 0x84

#define REPORT_ID_KEYBOARD 1
#define REPORT_ID_MOUSE 2
#define REPORT_ID_POINTER 3

void usb_descriptors_init(void);
/* In the boot mode the device is only a drive and a keyboard, which is what a
 * BIOS can handle. Takes effect when the PC connects the next time. */
void usb_descriptors_set_boot_mode(bool boot_mode);
bool usb_descriptors_boot_mode(void);
