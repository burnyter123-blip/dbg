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
    USB_MODE_BOOT,
    USB_MODE_CARD_SETUP,
    USB_MODE_NET,
} usb_mode_t;

void usb_descriptors_set_mode(usb_mode_t mode);
usb_mode_t usb_descriptors_mode(void);
