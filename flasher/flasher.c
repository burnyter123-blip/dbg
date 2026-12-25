#include "flasher.h"

#include <stddef.h>

#include "hash.h"

enum {
    SLIP_END = 0xc0,
    SLIP_ESCAPE = 0xdb,
    SLIP_ESCAPED_END = 0xdc,
    SLIP_ESCAPED_ESCAPE = 0xdd,
};

enum {
    OP_FLASH_BEGIN = 0x02,
    OP_FLASH_DATA = 0x03,
    OP_SYNC = 0x08,
    OP_WRITE_REGISTER = 0x09,
    OP_READ_REGISTER = 0x0a,
    OP_SET_PARAMETERS = 0x0b,
    OP_ATTACH = 0x0d,
    OP_READ_FLASH = 0x0e,
    OP_CHANGE_BAUD = 0x0f,
    OP_MD5 = 0x13,
    OP_SECURITY = 0x14,
};

enum {
    STEP_NONE,

    STEP_SYNC,
    STEP_SECURITY,
    STEP_PORT,
    STEP_WATCHDOG_UNLOCK,
    STEP_WATCHDOG_OFF,
    STEP_WATCHDOG_LOCK,
    STEP_SECOND_UNLOCK,
    STEP_SECOND_READ,
    STEP_SECOND_FEED,
    STEP_SECOND_LOCK,
    STEP_BAUD,
    STEP_BAUD_PAUSE,
    STEP_ATTACH,
    STEP_ID_KEEP_USER,
    STEP_ID_KEEP_COMMAND,
    STEP_ID_LENGTH,
    STEP_ID_USER,
    STEP_ID_COMMAND,
    STEP_ID_CLEAR,
    STEP_ID_RUN,
    STEP_ID_WAIT,
    STEP_ID_RESULT,
    STEP_ID_USER_BACK,
    STEP_ID_COMMAND_BACK,
    STEP_PARAMETERS,
    STEP_CONNECTED,

    STEP_READ,

    STEP_BEGIN,
    STEP_DATA,
    STEP_MD5,

    STEP_ERASE,

    STEP_RESTART_FLAG,
    STEP_RESTART_UNLOCK,
    STEP_RESTART_TIME,
    STEP_RESTART_ON,
    STEP_RESTART_LOCK,
};

#define OUT_LENGTH 2200
#define FRAME_LENGTH 128
#define HEADER_LENGTH 8
#define BLOCK_LENGTH 0x400
#define READ_LENGTH 64
#define SECURITY_LENGTH 20
#define MD5_TEXT_LENGTH 32

#define SHORT_TIME 3000
#define SYNC_TIME 100
#define SYNC_TRIES 70
#define DATA_TRIES 3
#define WAIT_TRIES 10
#define BAUD_PAUSE 50
#define RESTART_PAUSE 500
#define BYTES_PER_ERASE_MS 25
#define BYTES_PER_MD5_MS 125

#define CHECKSUM_SEED 0xef
#define ALL_BITS 0xffffffffu

#define PORT_IN_USE 0x3fcef14c
#define PORT_USB_OTG 3
#define PORT_USB_SERIAL 4

#define CLOCK_BASE 0x60008000
#define WATCHDOG_CONFIG (CLOCK_BASE + 0x98)
#define WATCHDOG_TIME (CLOCK_BASE + 0x9c)
#define WATCHDOG_PROTECT (CLOCK_BASE + 0xb0)
#define WATCHDOG_KEY 0x50d83aa1
#define WATCHDOG_RESTART ((1u << 31) | (5u << 28) | (1u << 8) | 2u)
#define WATCHDOG_TICKS 2000
#define SECOND_CONFIG (CLOCK_BASE + 0xb4)
#define SECOND_PROTECT (CLOCK_BASE + 0xb8)
#define SECOND_KEY 0x8f1d312a
#define SECOND_FEEDS_ITSELF (1u << 31)
#define FORCE_DOWNLOAD (CLOCK_BASE + 0x12c)
#define FORCE_DOWNLOAD_BIT 1

#define SPI_BASE 0x60002000
#define SPI_RUN (SPI_BASE + 0x00)
#define SPI_USER (SPI_BASE + 0x18)
#define SPI_COMMAND (SPI_BASE + 0x20)
#define SPI_ANSWER_BITS (SPI_BASE + 0x28)
#define SPI_DATA (SPI_BASE + 0x58)
#define SPI_RUN_USER (1u << 18)
#define SPI_USER_COMMAND (1u << 31)
#define SPI_USER_ANSWER (1u << 28)
#define SPI_COMMAND_BYTE (7u << 28)
#define SPI_READ_ID 0x9f
#define ID_BITS 24

#define SECURE_DOWNLOAD (1u << 2)
#define SMALLEST_SIZE_CODE 0x12
#define LARGEST_SIZE_CODE 0x19
#define USUAL_FLASH (4u * 1024 * 1024)
#define FLASH_BLOCK (64u * 1024)
#define FLASH_SECTOR (4u * 1024)
#define FLASH_PAGE 256u
#define FLASH_STATUS_MASK 0xffffu

typedef struct {
    uint32_t address;
    const uint8_t *data;
    uint32_t length;
} part_t;

struct flasher {
    uint8_t state;
    uint8_t error;
    uint8_t detail;
    uint8_t step;

    bool is_waiting;
    uint8_t asked;
    uint8_t tries;
    uint16_t answer_length;
    bool is_timed;
    uint32_t time;
    uint32_t deadline;

    uint32_t wanted_baud;
    uint32_t baud;
    bool is_usb;
    uint32_t flash_id;
    uint32_t flash_size;
    uint32_t kept_user;
    uint32_t kept_command;
    uint32_t kept;

    part_t parts[FLASHER_PARTS];
    uint32_t part_count;
    uint32_t part;
    uint32_t block;
    uint32_t done;
    uint32_t total;

    uint32_t read_address;
    uint8_t *read_into;
    uint32_t read_length;

    uint32_t erase_address;
    uint32_t erase_length;

    uint8_t out[OUT_LENGTH];
    uint32_t out_length;
    uint8_t frame[FRAME_LENGTH];
    uint32_t frame_length;
    bool in_frame;
    bool is_escaped;
    bool is_too_long;
};

static void put(flasher_t *f, uint8_t byte)
{
    if (f->out_length + 2 > OUT_LENGTH) return;
    if (byte == SLIP_END) {
        f->out[f->out_length++] = SLIP_ESCAPE;
        f->out[f->out_length++] = SLIP_ESCAPED_END;
    } else if (byte == SLIP_ESCAPE) {
        f->out[f->out_length++] = SLIP_ESCAPE;
        f->out[f->out_length++] = SLIP_ESCAPED_ESCAPE;
    } else {
        f->out[f->out_length++] = byte;
    }
}

static void put_word(flasher_t *f, uint32_t word)
{
    for (int shift = 0; shift < 32; shift += 8) put(f, (uint8_t)(word >> shift));
}

static void open_request(flasher_t *f, uint8_t op, uint32_t length, uint32_t checksum, uint32_t answer_length, uint32_t time)
{
    f->out_length = 0;
    f->out[f->out_length++] = SLIP_END;
    put(f, 0);
    put(f, op);
    put(f, (uint8_t)length);
    put(f, (uint8_t)(length >> 8));
    put_word(f, checksum);
    f->asked = op;
    f->answer_length = (uint16_t)answer_length;
    f->time = time;
    f->is_timed = false;
    f->is_waiting = true;
}

static void close_request(flasher_t *f)
{
    if (f->out_length < OUT_LENGTH) f->out[f->out_length++] = SLIP_END;
}

static void ask(flasher_t *f, uint8_t op, const uint32_t *words, uint32_t count, uint32_t answer_length, uint32_t time)
{
    open_request(f, op, 4 * count, 0, answer_length, time);
    for (uint32_t i = 0; i < count; i++) put_word(f, words[i]);
    close_request(f);
}

static void read_register(flasher_t *f, uint32_t address) { ask(f, OP_READ_REGISTER, &address, 1, 0, SHORT_TIME); }

static void write_bits(flasher_t *f, uint32_t address, uint32_t value, uint32_t mask)
{
    const uint32_t words[] = {address, value, mask, 0};
    ask(f, OP_WRITE_REGISTER, words, 4, 0, SHORT_TIME);
}

static void write_register(flasher_t *f, uint32_t address, uint32_t value) { write_bits(f, address, value, ALL_BITS); }

static void finish(flasher_t *f)
{
    f->state = FLASHER_DONE;
    f->step = STEP_NONE;
    f->is_waiting = false;
    f->part_count = 0;
}

static void fail(flasher_t *f, uint8_t error, uint8_t detail)
{
    f->state = FLASHER_FAILED;
    f->error = error;
    f->detail = detail;
    f->step = STEP_NONE;
    f->is_waiting = false;
    f->part_count = 0;
}

static uint32_t at_least_short(uint32_t time) { return time < SHORT_TIME ? SHORT_TIME : time; }

static uint32_t blocks_of(uint32_t length) { return (length + BLOCK_LENGTH - 1) / BLOCK_LENGTH; }

static void begin(flasher_t *f, uint32_t address, uint32_t length)
{
    const uint32_t words[] = {length, blocks_of(length), BLOCK_LENGTH, address, 0};
    ask(f, OP_FLASH_BEGIN, words, 5, 0, at_least_short(length / BYTES_PER_ERASE_MS));
}

static void send_block(flasher_t *f)
{
    const part_t *part = &f->parts[f->part];
    uint32_t start = f->block * BLOCK_LENGTH;
    uint32_t filled = part->length - start < BLOCK_LENGTH ? part->length - start : BLOCK_LENGTH;
    uint8_t checksum = CHECKSUM_SEED;
    for (uint32_t i = 0; i < filled; i++) checksum ^= part->data[start + i];
    if ((BLOCK_LENGTH - filled) % 2) checksum ^= 0xff;
    open_request(f, OP_FLASH_DATA, 16 + BLOCK_LENGTH, checksum, 0, SHORT_TIME);
    put_word(f, BLOCK_LENGTH);
    put_word(f, f->block);
    put_word(f, 0);
    put_word(f, 0);
    for (uint32_t i = 0; i < BLOCK_LENGTH; i++) put(f, i < filled ? part->data[start + i] : 0xff);
    close_request(f);
}

static void enter(flasher_t *f)
{
    switch (f->step) {
    case STEP_SYNC: {
        open_request(f, OP_SYNC, 36, 0, 0, SYNC_TIME);
        const uint8_t start[] = {0x07, 0x07, 0x12, 0x20};
        for (int i = 0; i < 4; i++) put(f, start[i]);
        for (int i = 0; i < 32; i++) put(f, 0x55);
        close_request(f);
        break;
    }
    case STEP_SECURITY:
        ask(f, OP_SECURITY, NULL, 0, SECURITY_LENGTH, SHORT_TIME);
        break;
    case STEP_PORT:
        read_register(f, PORT_IN_USE);
        break;
    case STEP_WATCHDOG_UNLOCK:
        write_register(f, WATCHDOG_PROTECT, WATCHDOG_KEY);
        break;
    case STEP_WATCHDOG_OFF:
        write_register(f, WATCHDOG_CONFIG, 0);
        break;
    case STEP_WATCHDOG_LOCK:
        write_register(f, WATCHDOG_PROTECT, 0);
        break;
    case STEP_SECOND_UNLOCK:
        write_register(f, SECOND_PROTECT, SECOND_KEY);
        break;
    case STEP_SECOND_READ:
        read_register(f, SECOND_CONFIG);
        break;
    case STEP_SECOND_FEED:
        write_register(f, SECOND_CONFIG, f->kept | SECOND_FEEDS_ITSELF);
        break;
    case STEP_SECOND_LOCK:
        write_register(f, SECOND_PROTECT, 0);
        break;
    case STEP_BAUD: {
        const uint32_t words[] = {f->wanted_baud, 0};
        ask(f, OP_CHANGE_BAUD, words, 2, 0, SHORT_TIME);
        break;
    }
    case STEP_BAUD_PAUSE:
        f->is_waiting = false;
        f->time = BAUD_PAUSE;
        f->is_timed = false;
        break;
    case STEP_ATTACH: {
        const uint32_t words[] = {0, 0};
        ask(f, OP_ATTACH, words, 2, 0, SHORT_TIME);
        break;
    }
    case STEP_ID_KEEP_USER:
        read_register(f, SPI_USER);
        break;
    case STEP_ID_KEEP_COMMAND:
        read_register(f, SPI_COMMAND);
        break;
    case STEP_ID_LENGTH:
        write_register(f, SPI_ANSWER_BITS, ID_BITS - 1);
        break;
    case STEP_ID_USER:
        write_register(f, SPI_USER, SPI_USER_COMMAND | SPI_USER_ANSWER);
        break;
    case STEP_ID_COMMAND:
        write_register(f, SPI_COMMAND, SPI_COMMAND_BYTE | SPI_READ_ID);
        break;
    case STEP_ID_CLEAR:
        write_register(f, SPI_DATA, 0);
        break;
    case STEP_ID_RUN:
        write_register(f, SPI_RUN, SPI_RUN_USER);
        break;
    case STEP_ID_WAIT:
        read_register(f, SPI_RUN);
        break;
    case STEP_ID_RESULT:
        read_register(f, SPI_DATA);
        break;
    case STEP_ID_USER_BACK:
        write_register(f, SPI_USER, f->kept_user);
        break;
    case STEP_ID_COMMAND_BACK:
        write_register(f, SPI_COMMAND, f->kept_command);
        break;
    case STEP_PARAMETERS: {
        uint32_t size = f->flash_size ? f->flash_size : USUAL_FLASH;
        const uint32_t words[] = {0, size, FLASH_BLOCK, FLASH_SECTOR, FLASH_PAGE, FLASH_STATUS_MASK};
        ask(f, OP_SET_PARAMETERS, words, 6, 0, SHORT_TIME);
        break;
    }
    case STEP_CONNECTED:
        finish(f);
        break;
    case STEP_READ: {
        uint32_t left = f->read_length - f->done;
        const uint32_t words[] = {f->read_address + f->done, left < READ_LENGTH ? left : READ_LENGTH};
        ask(f, OP_READ_FLASH, words, 2, READ_LENGTH, SHORT_TIME);
        break;
    }
    case STEP_BEGIN:
        begin(f, f->parts[f->part].address, f->parts[f->part].length);
        break;
    case STEP_DATA:
        send_block(f);
        break;
    case STEP_MD5: {
        const part_t *part = &f->parts[f->part];
        const uint32_t words[] = {part->address, part->length, 0, 0};
        ask(f, OP_MD5, words, 4, MD5_TEXT_LENGTH, at_least_short(part->length / BYTES_PER_MD5_MS));
        break;
    }
    case STEP_ERASE:
        begin(f, f->erase_address, f->erase_length);
        break;
    case STEP_RESTART_FLAG:
        write_bits(f, FORCE_DOWNLOAD, 0, FORCE_DOWNLOAD_BIT);
        break;
    case STEP_RESTART_UNLOCK:
        write_register(f, WATCHDOG_PROTECT, WATCHDOG_KEY);
        break;
    case STEP_RESTART_TIME:
        write_register(f, WATCHDOG_TIME, WATCHDOG_TICKS);
        break;
    case STEP_RESTART_ON:
        write_register(f, WATCHDOG_CONFIG, WATCHDOG_RESTART);
        f->time = RESTART_PAUSE;
        break;
    case STEP_RESTART_LOCK:
        write_register(f, WATCHDOG_PROTECT, 0);
        f->time = RESTART_PAUSE;
        break;
    default:
        break;
    }
}

static void go(flasher_t *f, uint8_t step)
{
    f->step = step;
    f->tries = 0;
    enter(f);
}

static uint32_t word_at(const uint8_t *bytes) { return bytes[0] | bytes[1] << 8 | bytes[2] << 16 | (uint32_t)bytes[3] << 24; }

static bool same_md5(const part_t *part, const uint8_t *text)
{
    static const char DIGITS[] = "0123456789abcdef";
    uint8_t hash[HASH_MD5_LENGTH];
    hash_md5(part->data, part->length, hash);
    for (int i = 0; i < HASH_MD5_LENGTH; i++) {
        uint8_t high = text[2 * i] | 0x20, low = text[2 * i + 1] | 0x20;
        if (high != (uint8_t)DIGITS[hash[i] >> 4] || low != (uint8_t)DIGITS[hash[i] & 15]) return false;
    }
    return true;
}

static void next_part(flasher_t *f)
{
    f->part++;
    f->block = 0;
    if (f->part == f->part_count) {
        finish(f);
    } else {
        go(f, STEP_BEGIN);
    }
}

static void answered(flasher_t *f, uint32_t value, const uint8_t *data)
{
    switch (f->step) {
    case STEP_SECURITY:
        if (word_at(data + 12) != FLASHER_CHIP_ESP32S3) return fail(f, FLASHER_WRONG_CHIP, data[12]);
        if (word_at(data) & SECURE_DOWNLOAD) return fail(f, FLASHER_LOCKED, 0);
        break;
    case STEP_PORT:
        f->is_usb = value == PORT_USB_SERIAL || value == PORT_USB_OTG;
        if (value != PORT_USB_SERIAL) return go(f, f->wanted_baud && !f->is_usb ? STEP_BAUD : STEP_ATTACH);
        break;
    case STEP_SECOND_READ:
        f->kept = value;
        break;
    case STEP_SECOND_LOCK:
        return go(f, STEP_ATTACH);
    case STEP_BAUD:
        f->baud = f->wanted_baud;
        break;
    case STEP_ID_KEEP_USER:
        f->kept_user = value;
        break;
    case STEP_ID_KEEP_COMMAND:
        f->kept_command = value;
        break;
    case STEP_ID_WAIT:
        if (value & SPI_RUN_USER) {
            if (++f->tries >= WAIT_TRIES) return fail(f, FLASHER_SILENT, 0);
            return enter(f);
        }
        break;
    case STEP_ID_RESULT: {
        f->flash_id = value & 0xffffff;
        uint32_t code = (value >> 16) & 0xff;
        f->flash_size = code >= SMALLEST_SIZE_CODE && code <= LARGEST_SIZE_CODE ? 1u << code : 0;
        break;
    }
    case STEP_READ: {
        uint32_t left = f->read_length - f->done;
        uint32_t count = left < READ_LENGTH ? left : READ_LENGTH;
        for (uint32_t i = 0; i < count; i++) f->read_into[f->done + i] = data[i];
        f->done += count;
        if (f->done == f->read_length) return finish(f);
        return go(f, STEP_READ);
    }
    case STEP_BEGIN:
        return go(f, f->parts[f->part].length ? STEP_DATA : STEP_MD5);
    case STEP_DATA: {
        const part_t *part = &f->parts[f->part];
        uint32_t start = f->block * BLOCK_LENGTH;
        f->done += part->length - start < BLOCK_LENGTH ? part->length - start : BLOCK_LENGTH;
        f->block++;
        return go(f, f->block == blocks_of(part->length) ? STEP_MD5 : STEP_DATA);
    }
    case STEP_MD5:
        if (f->parts[f->part].length && !same_md5(&f->parts[f->part], data)) return fail(f, FLASHER_MISMATCH, (uint8_t)f->part);
        return next_part(f);
    case STEP_ERASE:
    case STEP_RESTART_LOCK:
        return finish(f);
    default:
        break;
    }
    go(f, f->step + 1);
}

static void take_frame(flasher_t *f)
{
    if (!f->is_waiting || f->frame_length < HEADER_LENGTH) return;
    const uint8_t *frame = f->frame;
    if (frame[0] != 1 || frame[1] != f->asked) return;
    uint32_t length = frame[2] | frame[3] << 8;
    if (length > f->frame_length - HEADER_LENGTH) return;
    const uint8_t *data = frame + HEADER_LENGTH;
    if (f->step == STEP_SYNC) return go(f, STEP_SECURITY);
    if (length < f->answer_length + 2u) {
        if (f->step == STEP_SECURITY) return fail(f, FLASHER_WRONG_CHIP, 0);
        if (length >= 2 && data[0]) return fail(f, FLASHER_REFUSED, data[1]);
        return;
    }
    if (data[f->answer_length]) {
        if (f->step == STEP_SECURITY) return fail(f, FLASHER_WRONG_CHIP, 0);
        if (f->step == STEP_DATA && ++f->tries < DATA_TRIES) return enter(f);
        return fail(f, FLASHER_REFUSED, data[f->answer_length + 1]);
    }
    f->is_waiting = false;
    answered(f, word_at(frame + 4), data);
}

uint32_t flasher_size(void) { return sizeof(flasher_t); }

void flasher_init(flasher_t *f)
{
    uint8_t *bytes = (uint8_t *)f;
    for (uint32_t i = 0; i < sizeof(flasher_t); i++) bytes[i] = 0;
}

void flasher_tick(flasher_t *f, uint32_t now)
{
    if (f->state != FLASHER_BUSY) return;
    if (!f->is_timed) {
        f->is_timed = true;
        f->deadline = now + f->time;
        return;
    }
    if ((int32_t)(now - f->deadline) < 0) return;
    if (f->step == STEP_BAUD_PAUSE) return go(f, STEP_ATTACH);
    if (!f->is_waiting) return;
    if (f->step == STEP_SYNC && ++f->tries < SYNC_TRIES) return enter(f);
    if (f->step == STEP_RESTART_ON || f->step == STEP_RESTART_LOCK) return finish(f);
    fail(f, FLASHER_SILENT, 0);
}

void flasher_receive(flasher_t *f, const uint8_t *data, uint32_t length)
{
    for (uint32_t i = 0; i < length; i++) {
        uint8_t byte = data[i];
        if (byte == SLIP_END) {
            if (f->in_frame && f->frame_length && !f->is_too_long) take_frame(f);
            f->in_frame = true;
            f->frame_length = 0;
            f->is_escaped = false;
            f->is_too_long = false;
            continue;
        }
        if (!f->in_frame) continue;
        if (f->is_escaped) {
            f->is_escaped = false;
            byte = byte == SLIP_ESCAPED_END ? SLIP_END : SLIP_ESCAPE;
        } else if (byte == SLIP_ESCAPE) {
            f->is_escaped = true;
            continue;
        }
        if (f->frame_length == FRAME_LENGTH) {
            f->is_too_long = true;
        } else {
            f->frame[f->frame_length++] = byte;
        }
    }
}

uint32_t flasher_send(flasher_t *f, uint8_t *into, uint32_t capacity)
{
    uint32_t count = f->out_length < capacity ? f->out_length : capacity;
    for (uint32_t i = 0; i < count; i++) into[i] = f->out[i];
    for (uint32_t i = count; i < f->out_length; i++) f->out[i - count] = f->out[i];
    f->out_length -= count;
    return count;
}

static bool start(flasher_t *f)
{
    if (f->state == FLASHER_BUSY) return false;
    f->state = FLASHER_BUSY;
    f->error = FLASHER_OK;
    f->detail = 0;
    f->done = 0;
    f->total = 0;
    f->part = 0;
    f->block = 0;
    f->out_length = 0;
    return true;
}

void flasher_connect(flasher_t *f, uint32_t baud)
{
    if (!start(f)) return;
    f->part_count = 0;
    f->wanted_baud = baud;
    f->baud = 0;
    f->in_frame = false;
    go(f, STEP_SYNC);
}

void flasher_read(flasher_t *f, uint32_t address, uint8_t *into, uint32_t length)
{
    if (!start(f)) return;
    f->part_count = 0;
    f->read_address = address;
    f->read_into = into;
    f->read_length = length;
    f->total = length;
    if (!length) return finish(f);
    go(f, STEP_READ);
}

bool flasher_add(flasher_t *f, uint32_t address, const uint8_t *data, uint32_t length)
{
    if (f->state == FLASHER_BUSY || f->part_count == FLASHER_PARTS) return false;
    f->parts[f->part_count++] = (part_t){address, data, length};
    return true;
}

void flasher_write(flasher_t *f)
{
    uint32_t count = f->part_count;
    if (!start(f)) return;
    if (!count) return fail(f, FLASHER_MISUSED, 0);
    for (uint32_t i = 0; i < count; i++) f->total += f->parts[i].length;
    go(f, STEP_BEGIN);
}

void flasher_erase(flasher_t *f, uint32_t address, uint32_t length)
{
    if (!start(f)) return;
    f->part_count = 0;
    f->erase_address = address;
    f->erase_length = length;
    go(f, STEP_ERASE);
}

void flasher_restart(flasher_t *f)
{
    if (!start(f)) return;
    f->part_count = 0;
    go(f, STEP_RESTART_FLAG);
}

int flasher_state(const flasher_t *f) { return f->state; }
int flasher_error(const flasher_t *f) { return f->error; }
int flasher_detail(const flasher_t *f) { return f->detail; }
uint32_t flasher_done(const flasher_t *f) { return f->done; }
uint32_t flasher_total(const flasher_t *f) { return f->total; }
uint32_t flasher_part(const flasher_t *f) { return f->part; }
uint32_t flasher_baud(const flasher_t *f) { return f->baud; }
uint32_t flasher_flash_size(const flasher_t *f) { return f->flash_size; }
bool flasher_is_usb(const flasher_t *f) { return f->is_usb; }

int flasher_phase(const flasher_t *f)
{
    if (f->state != FLASHER_BUSY) return FLASHER_RESTING;
    switch (f->step) {
    case STEP_READ:
        return FLASHER_READING;
    case STEP_BEGIN:
    case STEP_ERASE:
        return FLASHER_ERASING;
    case STEP_DATA:
        return FLASHER_WRITING;
    case STEP_MD5:
        return FLASHER_CHECKING;
    default:
        return f->step >= STEP_RESTART_FLAG ? FLASHER_RESTARTING : FLASHER_CONNECTING;
    }
}

void flasher_sha256(const uint8_t *data, uint32_t length, uint8_t hash[FLASHER_HASH_LENGTH]) { hash_sha256(data, length, hash); }

#define IMAGE_MAGIC 0xe9
#define IMAGE_HEADER 24
#define IMAGE_SEGMENTS 1
#define IMAGE_FLASH 3
#define IMAGE_HAS_HASH 23
#define MEGABYTE (1024u * 1024)

bool flasher_fit_bootloader(uint8_t *image, uint32_t length, uint32_t flash_bytes)
{
    if (length < IMAGE_HEADER || image[0] != IMAGE_MAGIC) return false;
    uint8_t code;
    if (flash_bytes >= 16 * MEGABYTE) {
        code = 0x40;
    } else if (flash_bytes >= 8 * MEGABYTE) {
        code = 0x30;
    } else if (flash_bytes >= 4 * MEGABYTE) {
        code = 0x20;
    } else {
        return false;
    }
    uint32_t end = IMAGE_HEADER;
    for (int segment = 0; segment < image[IMAGE_SEGMENTS]; segment++) {
        if (end + 8 > length) return false;
        uint32_t size = word_at(image + end + 4);
        if (size > length - end - 8) return false;
        end += 8 + size;
    }
    end = (end / 16 + 1) * 16;
    if (image[IMAGE_HAS_HASH] == 1 && end + HASH_SHA256_LENGTH > length) return false;
    image[IMAGE_FLASH] = code | (image[IMAGE_FLASH] & 0x0f);
    if (image[IMAGE_HAS_HASH] == 1) hash_sha256(image, end, image + end);
    return true;
}

#define ENTRY_LENGTH 32
#define ENTRY_NAME 12
#define ENTRY_MAGIC 0x50aa
#define TYPE_DATA 1
#define SUBTYPE_BOARD 0x40

bool flasher_find_board(const uint8_t *table, uint32_t length, uint32_t *offset, uint32_t *size)
{
    static const char NAME[] = "board";
    for (uint32_t at = 0; at + ENTRY_LENGTH <= length; at += ENTRY_LENGTH) {
        const uint8_t *entry = table + at;
        if ((entry[0] | entry[1] << 8) != ENTRY_MAGIC) return false;
        if (entry[2] != TYPE_DATA || entry[3] != SUBTYPE_BOARD) continue;
        bool is_named = true;
        for (uint32_t i = 0; i < sizeof(NAME); i++) is_named = is_named && entry[ENTRY_NAME + i] == (uint8_t)NAME[i];
        if (!is_named) continue;
        *offset = word_at(entry + 4);
        *size = word_at(entry + 8);
        return true;
    }
    return false;
}
