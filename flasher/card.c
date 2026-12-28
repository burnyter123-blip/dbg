#include "card.h"

#include <stddef.h>

enum {
    JOB_NONE,
    JOB_INFO,
    JOB_LIST,
    JOB_HASH,
    JOB_WRITE,
    JOB_PLAIN,
};

enum {
    STEP_REPLY,
    STEP_GIVING,
    STEP_WRITTEN,
};

#define MESSAGE_LENGTH 1024
#define OUT_LENGTH (16 * 1024)
#define REQUEST_ROOM 512
#define TEXT_LENGTH 160
#define SHORT_LENGTH 48
#define HASH_LENGTH 64

#define QUIET_TIME 30000
#define FORMAT_TIME 120000

typedef struct {
    char name[CARD_NAME_LENGTH + 1];
    uint32_t size;
    bool is_directory;
} entry_t;

struct card {
    uint8_t state;
    uint8_t error;
    uint8_t job;
    uint8_t step;
    uint32_t id;
    uint32_t left;
    uint32_t progress;
    char problem[TEXT_LENGTH];

    bool is_timed;
    uint32_t time;
    uint32_t deadline;

    bool is_greeted;
    bool is_locked;
    uint8_t kind;
    uint32_t protocol;
    uint64_t bytes;
    uint64_t free_bytes;
    char firmware[SHORT_LENGTH];
    char board[SHORT_LENGTH];
    char board_problem[TEXT_LENGTH];

    entry_t entries[CARD_ENTRIES];
    uint32_t entry_count;
    uint32_t next;

    bool found;
    uint32_t file_size;
    char file_hash[HASH_LENGTH + 1];

    uint8_t out[OUT_LENGTH];
    uint32_t out_length;
    uint8_t message[2 + MESSAGE_LENGTH];
    uint32_t message_length;
};

static void copy(char *into, uint32_t capacity, const char *text)
{
    uint32_t at = 0;
    for (; text[at] != '\0' && at + 1 < capacity; at++) into[at] = text[at];
    into[at] = '\0';
}

static bool same(const char *a, const char *b)
{
    for (; *a != '\0' && *a == *b; a++, b++) {
    }
    return *a == *b;
}

static void quiet(card_t *c, uint32_t time)
{
    c->time = time;
    c->is_timed = false;
}

static void finish(card_t *c)
{
    c->state = CARD_DONE;
    c->job = JOB_NONE;
}

static void fail(card_t *c, uint8_t error, const char *problem)
{
    c->state = CARD_FAILED;
    c->error = error;
    c->job = JOB_NONE;
    copy(c->problem, sizeof(c->problem), problem);
}

static void put(card_t *c, char byte)
{
    if (c->out_length < OUT_LENGTH) c->out[c->out_length++] = (uint8_t)byte;
}

static void put_text(card_t *c, const char *text)
{
    for (; *text != '\0'; text++) put(c, *text);
}

static void put_quoted(card_t *c, const char *text)
{
    static const char DIGITS[] = "0123456789abcdef";
    put(c, '"');
    for (; *text != '\0'; text++) {
        unsigned char byte = (unsigned char)*text;
        if (byte == '"' || byte == '\\') {
            put(c, '\\');
            put(c, (char)byte);
        } else if (byte < 0x20) {
            put_text(c, "\\u00");
            put(c, DIGITS[byte >> 4]);
            put(c, DIGITS[byte & 15]);
        } else {
            put(c, (char)byte);
        }
    }
    put(c, '"');
}

static void put_number(card_t *c, uint32_t number)
{
    char digits[10];
    int count = 0;
    do {
        digits[count++] = (char)('0' + number % 10);
        number /= 10;
    } while (number > 0);
    while (count > 0) put(c, digits[--count]);
}

static bool start(card_t *c, uint8_t job, const char *method)
{
    if (c->state == CARD_BUSY) return false;
    c->state = CARD_BUSY;
    c->error = CARD_OK;
    c->problem[0] = '\0';
    c->job = job;
    c->step = STEP_REPLY;
    c->progress = 0;
    c->out_length = 2;
    c->id++;
    quiet(c, QUIET_TIME);
    put_text(c, "{\"id\":");
    put_number(c, c->id);
    put_text(c, ",\"method\":");
    put_quoted(c, method);
    put_text(c, ",\"params\":{");
    return true;
}

static void ask(card_t *c)
{
    put_text(c, "}}");
    uint32_t length = c->out_length - 2;
    if (length > REQUEST_ROOM) return fail(c, CARD_MISUSED, "The request is too long.");
    c->out[0] = (uint8_t)(length >> 8);
    c->out[1] = (uint8_t)length;
    if (c->is_greeted) return;
    static const char GREETING[] = "rdbg-card\n";
    uint32_t greeting = sizeof(GREETING) - 1;
    for (uint32_t i = c->out_length; i > 0; i--) c->out[i - 1 + greeting] = c->out[i - 1];
    for (uint32_t i = 0; i < greeting; i++) c->out[i] = (uint8_t)GREETING[i];
    c->out_length += greeting;
    c->is_greeted = true;
}

static void put_path(card_t *c, const char *path)
{
    put_text(c, "\"path\":");
    put_quoted(c, path);
}

static const char *skip_space(const char *at, const char *end)
{
    while (at < end && (*at == ' ' || *at == '\t' || *at == '\n' || *at == '\r')) at++;
    return at;
}

static const char *skip_string(const char *at, const char *end)
{
    for (at++; at < end; at++) {
        if (*at == '\\') {
            at++;
        } else if (*at == '"') {
            return at + 1;
        }
    }
    return NULL;
}

static const char *skip_value(const char *at, const char *end)
{
    if (at >= end) return NULL;
    if (*at == '"') return skip_string(at, end);
    if (*at == '{' || *at == '[') {
        int depth = 0;
        while (at < end) {
            if (*at == '"') {
                at = skip_string(at, end);
                if (at == NULL) return NULL;
                continue;
            }
            if (*at == '{' || *at == '[') depth++;
            if (*at == '}' || *at == ']') depth--;
            at++;
            if (depth == 0) return at;
        }
        return NULL;
    }
    const char *first = at;
    while (at < end && *at != ',' && *at != '}' && *at != ']' && *at != ' ') at++;
    return at > first ? at : NULL;
}

static bool is_name(const char *at, const char *end, const char *name)
{
    for (at++; *name != '\0'; at++, name++) {
        if (at >= end || *at != *name) return false;
    }
    return at < end && *at == '"';
}

static const char *member(const char *object, const char *end, const char *name)
{
    if (object == NULL || object >= end || *object != '{') return NULL;
    const char *at = skip_space(object + 1, end);
    while (at < end && *at == '"') {
        const char *after = skip_string(at, end);
        if (after == NULL) return NULL;
        const char *value = skip_space(after, end);
        if (value >= end || *value != ':') return NULL;
        value = skip_space(value + 1, end);
        if (is_name(at, end, name)) return value < end ? value : NULL;
        at = skip_value(value, end);
        if (at == NULL) return NULL;
        at = skip_space(at, end);
        if (at < end && *at == ',') at = skip_space(at + 1, end);
    }
    return NULL;
}

static int digit_of(char character)
{
    if (character >= '0' && character <= '9') return character - '0';
    if (character >= 'a' && character <= 'f') return character - 'a' + 10;
    if (character >= 'A' && character <= 'F') return character - 'A' + 10;
    return -1;
}

static bool text_of(const char *value, const char *end, char *into, uint32_t capacity)
{
    into[0] = '\0';
    if (value == NULL || value >= end || *value != '"') return false;
    uint32_t length = 0;
    for (const char *at = value + 1; at < end && *at != '"'; at++) {
        uint32_t code = (unsigned char)*at;
        if (*at == '\\' && at + 1 < end) {
            at++;
            switch (*at) {
            case 'n': code = '\n'; break;
            case 't': code = '\t'; break;
            case 'r': code = '\r'; break;
            case 'b': code = '\b'; break;
            case 'f': code = '\f'; break;
            case 'u': {
                code = 0;
                for (int i = 0; i < 4; i++) {
                    at++;
                    int digit = at < end ? digit_of(*at) : -1;
                    if (digit < 0) return false;
                    code = code << 4 | (uint32_t)digit;
                }
                break;
            }
            default: code = (unsigned char)*at; break;
            }
            if (code >= 0x80) code = '?';
        }
        if (length + 1 < capacity) into[length++] = (char)code;
    }
    into[length] = '\0';
    return true;
}

static bool number_of(const char *value, const char *end, uint64_t *number)
{
    if (value == NULL || value >= end || *value < '0' || *value > '9') return false;
    uint64_t sum = 0;
    int digits = 0;
    for (; value < end && *value >= '0' && *value <= '9'; value++) {
        if (++digits > 19) return false;
        sum = sum * 10 + (uint64_t)(*value - '0');
    }
    *number = sum;
    return true;
}

static bool is_word(const char *value, const char *end, const char *word)
{
    if (value == NULL) return false;
    for (; *word != '\0'; value++, word++) {
        if (value >= end || *value != *word) return false;
    }
    return true;
}

static bool take_info(card_t *c, const char *result, const char *end)
{
    char kind[16];
    uint64_t protocol;
    if (!text_of(member(result, end, "card"), end, kind, sizeof(kind)) ||
        !number_of(member(result, end, "protocol"), end, &protocol) ||
        !number_of(member(result, end, "size"), end, &c->bytes) ||
        !number_of(member(result, end, "free"), end, &c->free_bytes)) {
        return false;
    }
    c->protocol = (uint32_t)protocol;
    c->is_locked = is_word(member(result, end, "locked"), end, "true");
    c->kind = same(kind, "ready") ? CARD_READY : same(kind, "unreadable") ? CARD_UNREADABLE : CARD_MISSING;
    text_of(member(result, end, "firmware"), end, c->firmware, sizeof(c->firmware));
    text_of(member(result, end, "board"), end, c->board, sizeof(c->board));
    text_of(member(result, end, "board_problem"), end, c->board_problem, sizeof(c->board_problem));
    return true;
}

static bool take_list(card_t *c, const char *result, const char *end)
{
    const char *at = member(result, end, "entries");
    if (at == NULL || *at != '[') return false;
    c->entry_count = 0;
    at = skip_space(at + 1, end);
    while (at < end && *at == '{') {
        uint64_t size;
        if (c->entry_count == CARD_ENTRIES) return false;
        entry_t *entry = &c->entries[c->entry_count];
        const char *directory = member(at, end, "dir");
        if (!text_of(member(at, end, "name"), end, entry->name, sizeof(entry->name)) ||
            !number_of(member(at, end, "size"), end, &size) || directory == NULL) {
            return false;
        }
        entry->size = (uint32_t)size;
        entry->is_directory = is_word(directory, end, "true");
        c->entry_count++;
        at = skip_value(at, end);
        if (at == NULL) return false;
        at = skip_space(at, end);
        if (at < end && *at == ',') at = skip_space(at + 1, end);
    }
    uint64_t next;
    c->next = number_of(member(result, end, "next"), end, &next) ? (uint32_t)next : CARD_NO_NEXT;
    return true;
}

static bool take_hash(card_t *c, const char *result, const char *end)
{
    uint64_t size;
    c->found = number_of(member(result, end, "size"), end, &size);
    c->file_size = c->found ? (uint32_t)size : 0;
    text_of(member(result, end, "sha256"), end, c->file_hash, sizeof(c->file_hash));
    return c->found || is_word(member(result, end, "size"), end, "null");
}

static void take_result(card_t *c, const char *result, const char *end)
{
    bool is_read = true;
    switch (c->job) {
    case JOB_INFO: is_read = take_info(c, result, end); break;
    case JOB_LIST: is_read = take_list(c, result, end); break;
    case JOB_HASH: is_read = take_hash(c, result, end); break;
    case JOB_WRITE:
        c->out_length = 0;
        c->step = c->left > 0 ? STEP_GIVING : STEP_WRITTEN;
        return;
    default: break;
    }
    if (is_read) {
        finish(c);
    } else {
        fail(c, CARD_GARBLED, "The dongle sent an answer that cannot be read.");
    }
}

static void take_message(card_t *c, const char *text, const char *end)
{
    if (c->state != CARD_BUSY) return;
    quiet(c, c->time);
    char word[16];
    char problem[TEXT_LENGTH];
    uint64_t number;
    const char *event = member(text, end, "event");
    if (event != NULL) {
        if (!text_of(event, end, word, sizeof(word))) return;
        if (same(word, "progress") && number_of(member(text, end, "bytes"), end, &number)) {
            c->progress = (uint32_t)number;
        } else if (same(word, "failed") && c->job == JOB_WRITE) {
            text_of(member(text, end, "error"), end, problem, sizeof(problem));
            fail(c, CARD_REFUSED, problem);
        } else if (same(word, "written") && c->job == JOB_WRITE && c->step == STEP_WRITTEN) {
            finish(c);
        }
        return;
    }
    const char *id = member(text, end, "id");
    const char *error = member(text, end, "error");
    if (id == NULL) return;
    if (is_word(id, end, "null")) {
        text_of(error, end, problem, sizeof(problem));
        return fail(c, CARD_GARBLED, problem);
    }
    if (!number_of(id, end, &number) || number != c->id || c->step != STEP_REPLY) return;
    if (error != NULL) {
        text_of(error, end, problem, sizeof(problem));
        return fail(c, CARD_REFUSED, problem);
    }
    const char *result = member(text, end, "result");
    if (result == NULL || *result != '{') return fail(c, CARD_GARBLED, "The dongle sent an answer that cannot be read.");
    take_result(c, result, end);
}

uint32_t card_size(void) { return sizeof(card_t); }

void card_init(card_t *c)
{
    uint8_t *bytes = (uint8_t *)c;
    for (uint32_t i = 0; i < sizeof(card_t); i++) bytes[i] = 0;
    c->next = CARD_NO_NEXT;
}

void card_tick(card_t *c, uint32_t now)
{
    if (c->state != CARD_BUSY) return;
    if (!c->is_timed) {
        c->is_timed = true;
        c->deadline = now + c->time;
        return;
    }
    if ((int32_t)(now - c->deadline) >= 0) fail(c, CARD_SILENT, "The dongle does not answer.");
}

void card_receive(card_t *c, const uint8_t *data, uint32_t length)
{
    for (uint32_t i = 0; i < length; i++) {
        if (c->message_length < sizeof(c->message)) c->message[c->message_length] = data[i];
        c->message_length++;
        if (c->message_length < 2) continue;
        uint32_t wanted = (uint32_t)c->message[0] << 8 | c->message[1];
        if (wanted == 0 || wanted > MESSAGE_LENGTH) {
            c->message_length = 0;
            if (c->state == CARD_BUSY) fail(c, CARD_GARBLED, "The dongle sent something that is no message.");
            return;
        }
        if (c->message_length == 2 + wanted) {
            const char *text = (const char *)c->message + 2;
            c->message_length = 0;
            take_message(c, text, text + wanted);
        }
    }
}

uint32_t card_send(card_t *c, uint8_t *into, uint32_t capacity)
{
    if (c->state == CARD_FAILED) c->out_length = 0;
    uint32_t count = c->out_length < capacity ? c->out_length : capacity;
    for (uint32_t i = 0; i < count; i++) into[i] = c->out[i];
    for (uint32_t i = count; i < c->out_length; i++) c->out[i - count] = c->out[i];
    c->out_length -= count;
    return count;
}

void card_info(card_t *c)
{
    if (start(c, JOB_INFO, "info")) ask(c);
}

void card_list(card_t *c, const char *path, uint32_t from)
{
    if (!start(c, JOB_LIST, "list")) return;
    c->entry_count = 0;
    c->next = CARD_NO_NEXT;
    put_path(c, path);
    put_text(c, ",\"from\":");
    put_number(c, from);
    ask(c);
}

void card_hash(card_t *c, const char *path, uint32_t size)
{
    if (!start(c, JOB_HASH, "hash")) return;
    c->found = false;
    c->file_hash[0] = '\0';
    put_path(c, path);
    put_text(c, ",\"size\":");
    put_number(c, size);
    ask(c);
}

void card_write(card_t *c, const char *path, uint32_t size, const char *sha256)
{
    if (!start(c, JOB_WRITE, "write")) return;
    c->left = size;
    put_path(c, path);
    put_text(c, ",\"size\":");
    put_number(c, size);
    put_text(c, ",\"sha256\":");
    put_quoted(c, sha256);
    ask(c);
}

uint32_t card_room(const card_t *c)
{
    if (c->state != CARD_BUSY || c->job != JOB_WRITE || c->step != STEP_GIVING) return 0;
    uint32_t room = OUT_LENGTH - c->out_length;
    return room < c->left ? room : c->left;
}

uint32_t card_give(card_t *c, const uint8_t *data, uint32_t length)
{
    uint32_t room = card_room(c);
    uint32_t count = length < room ? length : room;
    for (uint32_t i = 0; i < count; i++) c->out[c->out_length + i] = data[i];
    c->out_length += count;
    c->left -= count;
    if (count > 0) quiet(c, c->time);
    if (c->left == 0 && c->job == JOB_WRITE && c->step == STEP_GIVING) c->step = STEP_WRITTEN;
    return count;
}

void card_remove(card_t *c, const char *path)
{
    if (!start(c, JOB_PLAIN, "remove")) return;
    put_path(c, path);
    ask(c);
}

void card_format(card_t *c)
{
    if (!start(c, JOB_PLAIN, "format")) return;
    quiet(c, FORMAT_TIME);
    ask(c);
}

void card_finish(card_t *c)
{
    if (start(c, JOB_PLAIN, "finish")) ask(c);
}

int card_state(const card_t *c) { return c->state; }
int card_error(const card_t *c) { return c->error; }
const char *card_problem(const card_t *c) { return c->problem; }
uint32_t card_progress(const card_t *c) { return c->progress; }
int card_kind(const card_t *c) { return c->kind; }
uint64_t card_bytes(const card_t *c) { return c->bytes; }
uint64_t card_free_bytes(const card_t *c) { return c->free_bytes; }
uint32_t card_protocol(const card_t *c) { return c->protocol; }
bool card_is_locked(const card_t *c) { return c->is_locked; }
const char *card_firmware(const card_t *c) { return c->firmware; }
const char *card_board(const card_t *c) { return c->board; }
const char *card_board_problem(const card_t *c) { return c->board_problem; }
uint32_t card_entry_count(const card_t *c) { return c->entry_count; }
const char *card_entry_name(const card_t *c, uint32_t index) { return index < c->entry_count ? c->entries[index].name : ""; }
uint32_t card_entry_size(const card_t *c, uint32_t index) { return index < c->entry_count ? c->entries[index].size : 0; }
bool card_entry_is_directory(const card_t *c, uint32_t index) { return index < c->entry_count && c->entries[index].is_directory; }
uint32_t card_next(const card_t *c) { return c->next; }
bool card_found(const card_t *c) { return c->found; }
uint32_t card_file_size(const card_t *c) { return c->file_size; }
const char *card_file_hash(const card_t *c) { return c->file_hash; }
