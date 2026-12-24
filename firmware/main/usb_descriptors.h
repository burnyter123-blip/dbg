#pragma once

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
typedef enum {
    USB_MODE_NORMAL,
    /* Only a drive and a keyboard, which is what a BIOS can handle. */
    USB_MODE_BOOT,
    /* Only a serial port, for the web flasher. */
    USB_MODE_CARD_SETUP,
} usb_mode_t;

/* Takes effect when the PC connects the next time. */
void usb_descriptors_set_mode(usb_mode_t mode);
usb_mode_t usb_descriptors_mode(void);
