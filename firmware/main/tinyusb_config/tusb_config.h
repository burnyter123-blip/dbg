#pragma once

#define CFG_TUSB_OS OPT_OS_FREERTOS
#define CFG_TUSB_OS_INC_PATH freertos/
#define CFG_TUSB_RHPORT0_MODE (OPT_MODE_DEVICE | OPT_MODE_FULL_SPEED)
#define CFG_TUD_ENABLED 1
#define CFG_TUD_ENDPOINT0_SIZE 64

#define CFG_TUD_CDC 1
#define CFG_TUD_MSC 1
#define CFG_TUD_HID 1

/* One packet at a time: the less is on its way when the agent closes the port,
 * the less can be left over (see core/link.c). */
#define CFG_TUD_CDC_TX_EPSIZE 64
#define CFG_TUD_CDC_RX_EPSIZE 64
#define CFG_TUD_CDC_RX_BUFSIZE 1024
#define CFG_TUD_CDC_TX_BUFSIZE 512
#define CFG_TUD_CDC_TX_OVERWRITABLE_IF_NOT_CONNECTED 0

#define CFG_TUD_MSC_EP_BUFSIZE 4096
#define CFG_TUD_HID_EP_BUFSIZE 16
