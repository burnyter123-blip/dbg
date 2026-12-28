#include "usb_descriptors.h"

#include "esp_mac.h"
#include "pointing.h"
#include "tusb.h"
#include <stdatomic.h>
#include <stdio.h>

#define VENDOR_ID 0x303a
#define PRODUCT_ID 0x4007
#define PRODUCT_ID_BOOT 0x4008
#define PRODUCT_ID_NET 0x4009
#define ADDRESS_SIZE 13

enum { INTERFACE_CDC, INTERFACE_CDC_DATA, INTERFACE_MSC, INTERFACE_HID, INTERFACE_COUNT };
enum { NET_INTERFACE_CARD, NET_INTERFACE_CARD_DATA, NET_INTERFACE_MSC, NET_INTERFACE_HID, NET_INTERFACE_COUNT };
enum { BOOT_INTERFACE_MSC, BOOT_INTERFACE_HID, BOOT_INTERFACE_COUNT };
enum { STRING_LANGUAGE, STRING_MANUFACTURER, STRING_PRODUCT, STRING_SERIAL, STRING_CDC, STRING_MSC, STRING_HID, STRING_NET, STRING_MAC, STRING_COUNT };

#define CONFIGURATION_LENGTH (TUD_CONFIG_DESC_LEN + TUD_CDC_DESC_LEN + TUD_MSC_DESC_LEN + TUD_HID_DESC_LEN)
#define NET_CONFIGURATION_LENGTH (TUD_CONFIG_DESC_LEN + TUD_CDC_NCM_DESC_LEN + TUD_MSC_DESC_LEN + TUD_HID_DESC_LEN)
#define BOOT_CONFIGURATION_LENGTH (TUD_CONFIG_DESC_LEN + TUD_MSC_DESC_LEN + TUD_HID_DESC_LEN)

static char serial_number[ADDRESS_SIZE];
static char card_address[ADDRESS_SIZE];
static _Atomic usb_mode_t mode;

static const char *const STRINGS[STRING_COUNT] = {
    [STRING_MANUFACTURER] = "rdbg",
    [STRING_PRODUCT] = "rdbg service dongle",
    [STRING_SERIAL] = serial_number,
    [STRING_CDC] = "rdbg agent port",
    [STRING_MSC] = "rdbg drive",
    [STRING_HID] = "rdbg keyboard and mouse",
    [STRING_NET] = "rdbg network",
    [STRING_MAC] = card_address,
};

#define DEVICE(product, class, subclass, protocol)      \
    {                                                   \
        .bLength = sizeof(tusb_desc_device_t),          \
        .bDescriptorType = TUSB_DESC_DEVICE,            \
        .bcdUSB = 0x0200,                               \
        .bDeviceClass = class,                          \
        .bDeviceSubClass = subclass,                    \
        .bDeviceProtocol = protocol,                    \
        .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE,      \
        .idVendor = VENDOR_ID,                          \
        .idProduct = product,                           \
        .bcdDevice = 0x0100,                            \
        .iManufacturer = STRING_MANUFACTURER,           \
        .iProduct = STRING_PRODUCT,                     \
        .iSerialNumber = STRING_SERIAL,                 \
        .bNumConfigurations = 1,                        \
    }

#define BUTTONS_REPORT                                  \
    HID_USAGE_PAGE(HID_USAGE_PAGE_BUTTON),              \
    HID_USAGE_MIN(1),                                   \
    HID_USAGE_MAX(3),                                   \
    HID_LOGICAL_MIN(0),                                 \
    HID_LOGICAL_MAX(1),                                 \
    HID_REPORT_COUNT(3),                                \
    HID_REPORT_SIZE(1),                                 \
    HID_INPUT(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),  \
    HID_REPORT_COUNT(1),                                \
    HID_REPORT_SIZE(5),                                 \
    HID_INPUT(HID_CONSTANT)

#define WHEEL_REPORT                                    \
    HID_USAGE(HID_USAGE_DESKTOP_WHEEL),                 \
    HID_LOGICAL_MIN(0x81),                              \
    HID_LOGICAL_MAX(0x7f),                              \
    HID_REPORT_COUNT(1),                                \
    HID_REPORT_SIZE(8),                                 \
    HID_INPUT(HID_DATA | HID_VARIABLE | HID_RELATIVE)

static const uint8_t HID_REPORT[] = {
    TUD_HID_REPORT_DESC_KEYBOARD(HID_REPORT_ID(REPORT_ID_KEYBOARD)),
    HID_USAGE_PAGE(HID_USAGE_PAGE_DESKTOP),
    HID_USAGE(HID_USAGE_DESKTOP_MOUSE),
    HID_COLLECTION(HID_COLLECTION_APPLICATION),
        HID_REPORT_ID(REPORT_ID_MOUSE)
        HID_USAGE(HID_USAGE_DESKTOP_POINTER),
        HID_COLLECTION(HID_COLLECTION_PHYSICAL),
            BUTTONS_REPORT,
            HID_USAGE_PAGE(HID_USAGE_PAGE_DESKTOP),
            HID_USAGE(HID_USAGE_DESKTOP_X),
            HID_USAGE(HID_USAGE_DESKTOP_Y),
            HID_LOGICAL_MIN_N(-32767, 2),
            HID_LOGICAL_MAX_N(32767, 2),
            HID_REPORT_COUNT(2),
            HID_REPORT_SIZE(16),
            HID_INPUT(HID_DATA | HID_VARIABLE | HID_RELATIVE),
            WHEEL_REPORT,
        HID_COLLECTION_END,
    HID_COLLECTION_END,
    HID_USAGE_PAGE(HID_USAGE_PAGE_DESKTOP),
    HID_USAGE(HID_USAGE_DESKTOP_POINTER),
    HID_COLLECTION(HID_COLLECTION_APPLICATION),
        HID_REPORT_ID(REPORT_ID_POINTER)
        HID_USAGE(HID_USAGE_DESKTOP_POINTER),
        HID_COLLECTION(HID_COLLECTION_PHYSICAL),
            BUTTONS_REPORT,
            HID_USAGE_PAGE(HID_USAGE_PAGE_DESKTOP),
            HID_USAGE(HID_USAGE_DESKTOP_X),
            HID_USAGE(HID_USAGE_DESKTOP_Y),
            HID_LOGICAL_MIN(0),
            HID_LOGICAL_MAX_N(POINTER_MAXIMUM, 2),
            HID_REPORT_COUNT(2),
            HID_REPORT_SIZE(16),
            HID_INPUT(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),
            WHEEL_REPORT,
        HID_COLLECTION_END,
    HID_COLLECTION_END,
};

#define DRIVE_INTERFACE(number) TUD_MSC_DESCRIPTOR(number, STRING_MSC, ENDPOINT_MSC_OUT, ENDPOINT_MSC_IN, 64)
#define INPUT_INTERFACE(number)                                                                                   \
    TUD_HID_DESCRIPTOR(number, STRING_HID, HID_ITF_PROTOCOL_KEYBOARD, sizeof(HID_REPORT), ENDPOINT_HID_IN,        \
                       CFG_TUD_HID_EP_BUFSIZE, 4)

static const uint8_t CONFIGURATION[] = {
    TUD_CONFIG_DESCRIPTOR(1, INTERFACE_COUNT, 0, CONFIGURATION_LENGTH, TUSB_DESC_CONFIG_ATT_REMOTE_WAKEUP, 500),
    TUD_CDC_DESCRIPTOR(INTERFACE_CDC, STRING_CDC, ENDPOINT_CDC_NOTIFICATION, 8, ENDPOINT_CDC_OUT, ENDPOINT_CDC_IN, 64),
    DRIVE_INTERFACE(INTERFACE_MSC),
    INPUT_INTERFACE(INTERFACE_HID),
};

static const uint8_t BOOT_CONFIGURATION[] = {
    TUD_CONFIG_DESCRIPTOR(1, BOOT_INTERFACE_COUNT, 0, BOOT_CONFIGURATION_LENGTH, TUSB_DESC_CONFIG_ATT_REMOTE_WAKEUP, 500),
    DRIVE_INTERFACE(BOOT_INTERFACE_MSC),
    INPUT_INTERFACE(BOOT_INTERFACE_HID),
};

static const uint8_t NET_CONFIGURATION[] = {
    TUD_CONFIG_DESCRIPTOR(1, NET_INTERFACE_COUNT, 0, NET_CONFIGURATION_LENGTH, TUSB_DESC_CONFIG_ATT_REMOTE_WAKEUP, 500),
    TUD_CDC_NCM_DESCRIPTOR(NET_INTERFACE_CARD, STRING_NET, STRING_MAC, ENDPOINT_CDC_NOTIFICATION, 64, ENDPOINT_CDC_OUT,
                           ENDPOINT_CDC_IN, 64, CFG_TUD_NET_MTU),
    DRIVE_INTERFACE(NET_INTERFACE_MSC),
    INPUT_INTERFACE(NET_INTERFACE_HID),
};

static const struct {
    tusb_desc_device_t device;
    const uint8_t *configuration;
} MODES[] = {
    [USB_MODE_NORMAL] = {DEVICE(PRODUCT_ID, TUSB_CLASS_MISC, MISC_SUBCLASS_COMMON, MISC_PROTOCOL_IAD), CONFIGURATION},
    [USB_MODE_BOOT] = {DEVICE(PRODUCT_ID_BOOT, 0, 0, 0), BOOT_CONFIGURATION},
    [USB_MODE_NET] = {DEVICE(PRODUCT_ID_NET, TUSB_CLASS_MISC, MISC_SUBCLASS_COMMON, MISC_PROTOCOL_IAD), NET_CONFIGURATION},
};

void usb_descriptors_set_mode(usb_mode_t new_mode)
{
    mode = new_mode;
}

usb_mode_t usb_descriptors_mode(void)
{
    return mode;
}

static void write_address(char text[ADDRESS_SIZE], esp_mac_type_t type)
{
    uint8_t mac[6];
    ESP_ERROR_CHECK(esp_read_mac(mac, type));
    snprintf(text, ADDRESS_SIZE, "%02X%02X%02X%02X%02X%02X", mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
}

void usb_descriptors_init(void)
{
    write_address(serial_number, ESP_MAC_BT);
    write_address(card_address, ESP_MAC_ETH);
}

const uint8_t *tud_descriptor_device_cb(void)
{
    return (const uint8_t *)&MODES[mode].device;
}

const uint8_t *tud_descriptor_configuration_cb(uint8_t index)
{
    return MODES[mode].configuration;
}

const uint8_t *tud_hid_descriptor_report_cb(uint8_t instance)
{
    return HID_REPORT;
}

const uint16_t *tud_descriptor_string_cb(uint8_t index, uint16_t language)
{
    static uint16_t descriptor[32];
    size_t length = 0;
    if (index == STRING_LANGUAGE) {
        descriptor[1] = 0x0409;
        length = 1;
    } else if (index < STRING_COUNT) {
        for (const char *c = STRINGS[index]; *c != '\0' && length < 31; c++) {
            descriptor[1 + length++] = (uint8_t)*c;
        }
    } else {
        return NULL;
    }
    descriptor[0] = (uint16_t)(TUSB_DESC_STRING << 8 | (2 * length + 2));
    return descriptor;
}
