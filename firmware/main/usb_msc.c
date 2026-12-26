#include "disc.h"
#include "storage.h"
#include "tusb.h"
#include "usb.h"
#include <string.h>

#define SENSE_MEDIUM_NOT_PRESENT 0x3a
#define SENSE_MEDIUM_CHANGED 0x28
#define SENSE_READ_ERROR 0x11
#define SENSE_INVALID_COMMAND 0x20
#define SENSE_INVALID_FIELD 0x24
#define DEVICE_TYPE_DISC 0x05

uint32_t tud_msc_inquiry2_cb(uint8_t lun, scsi_inquiry_resp_t *inquiry, uint32_t capacity)
{
    bool is_disc = storage_is_disc();
    memset(inquiry, 0, sizeof(*inquiry));
    inquiry->peripheral_device_type = is_disc ? DEVICE_TYPE_DISC : 0;
    inquiry->is_removable = 1;
    inquiry->version = 2;
    inquiry->response_data_format = 2;
    inquiry->additional_length = sizeof(*inquiry) - 5;
    memcpy(inquiry->vendor_id, "rdbg    ", 8);
    memcpy(inquiry->product_id, is_disc ? "DVD drive       " : "service drive   ", 16);
    memcpy(inquiry->product_rev, "1   ", 4);
    return sizeof(*inquiry);
}

bool tud_msc_test_unit_ready_cb(uint8_t lun)
{
    switch (storage_test_ready()) {
    case MEDIUM_READY:
        return true;
    case MEDIUM_CHANGED:
        tud_msc_set_sense(lun, SCSI_SENSE_UNIT_ATTENTION, SENSE_MEDIUM_CHANGED, 0);
        return false;
    case MEDIUM_ABSENT:
        break;
    }
    tud_msc_set_sense(lun, SCSI_SENSE_NOT_READY, SENSE_MEDIUM_NOT_PRESENT, 0);
    return false;
}

void tud_msc_capacity_cb(uint8_t lun, uint32_t *block_count, uint16_t *block_size)
{
    *block_count = storage_block_count();
    *block_size = (uint16_t)storage_block_size();
}

bool tud_msc_start_stop_cb(uint8_t lun, uint8_t power_condition, bool start, bool load_eject)
{
    if (load_eject && !start) {
        storage_eject();
        usb_apply_mode();
    }
    return true;
}

bool tud_msc_is_writable_cb(uint8_t lun)
{
    return false;
}

int32_t tud_msc_read10_cb(uint8_t lun, uint32_t block, uint32_t offset, void *buffer, uint32_t length)
{
    if (storage_read(block, offset, buffer, length)) {
        return (int32_t)length;
    }
    tud_msc_set_sense(lun, SCSI_SENSE_MEDIUM_ERROR, SENSE_READ_ERROR, 0);
    return -1;
}

int32_t tud_msc_write10_cb(uint8_t lun, uint32_t block, uint32_t offset, uint8_t *buffer, uint32_t length)
{
    return -1;
}

int32_t tud_msc_scsi_cb(uint8_t lun, const uint8_t command[16], void *buffer, uint16_t length)
{
    int given = storage_is_disc() ? disc_command(command, storage_block_count(), buffer, length) : DISC_NOT_SUPPORTED;
    if (given >= 0) {
        return given;
    }
    tud_msc_set_sense(lun, SCSI_SENSE_ILLEGAL_REQUEST, given == DISC_BAD_FIELD ? SENSE_INVALID_FIELD : SENSE_INVALID_COMMAND, 0);
    return -1;
}
