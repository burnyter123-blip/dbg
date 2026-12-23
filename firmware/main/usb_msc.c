#include "storage.h"
#include "tusb.h"
#include "usb.h"
#include <string.h>

#define SENSE_MEDIUM_NOT_PRESENT 0x3a
#define SENSE_MEDIUM_CHANGED 0x28
#define SENSE_READ_ERROR 0x11
#define SENSE_INVALID_COMMAND 0x20

void tud_msc_inquiry_cb(uint8_t lun, uint8_t vendor[8], uint8_t product[16], uint8_t revision[4])
{
    memcpy(vendor, "rdbg    ", 8);
    memcpy(product, "service drive   ", 16);
    memcpy(revision, "1   ", 4);
}

bool tud_msc_test_unit_ready_cb(uint8_t lun)
{
    switch (storage_test_ready()) {
    case STORAGE_READY:
        return true;
    case STORAGE_CHANGED:
        tud_msc_set_sense(lun, SCSI_SENSE_UNIT_ATTENTION, SENSE_MEDIUM_CHANGED, 0);
        return false;
    case STORAGE_ABSENT:
        break;
    }
    tud_msc_set_sense(lun, SCSI_SENSE_NOT_READY, SENSE_MEDIUM_NOT_PRESENT, 0);
    return false;
}

void tud_msc_capacity_cb(uint8_t lun, uint32_t *block_count, uint16_t *block_size)
{
    *block_count = storage_block_count();
    *block_size = STORAGE_BLOCK_SIZE;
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
    tud_msc_set_sense(lun, SCSI_SENSE_ILLEGAL_REQUEST, SENSE_INVALID_COMMAND, 0);
    return -1;
}
