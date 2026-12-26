#include "setup.h"

#include <assert.h>
#include <ctype.h>
#include <inttypes.h>
#include <string.h>
#include <strings.h>

#define PROGRESS_MS 500

bool setup_path_valid(const char *path)
{
    if (strlen(path) > SETUP_PATH_MAX || strcasecmp(path, SETUP_TEMPORARY) == 0) {
        return false;
    }
    while (true) {
        size_t length = strcspn(path, "/");
        if (length == 0 || path[length - 1] == '.') {
            return false;
        }
        for (size_t i = 0; i < length; i++) {
            if (!isalnum((unsigned char)path[i]) && strchr(".-_", path[i]) == NULL) {
                return false;
            }
        }
        if (path[length] == '\0') {
            return true;
        }
        path += length + 1;
    }
}

static bool receive_all(setup_t *setup, uint8_t *data, size_t length)
{
    while (length > 0) {
        size_t received = setup->operations.receive(data, length);
        if (received == 0) {
            return false;
        }
        data += received;
        length -= received;
    }
    return true;
}

static json_writer_t begin_message(setup_t *setup)
{
    return (json_writer_t){.data = setup->message + 2, .capacity = SETUP_MESSAGE_MAX + 1};
}

static void send_message(setup_t *setup, const json_writer_t *writer)
{
    assert(!writer->overflow);
    setup->message[0] = (char)(writer->length >> 8);
    setup->message[1] = (char)writer->length;
    setup->operations.send((const uint8_t *)setup->message, 2 + writer->length);
}

static void send_error(setup_t *setup, long id, const char *error)
{
    json_writer_t writer = begin_message(setup);
    if (id >= 0) {
        json_write(&writer, "{\"id\":%ld,\"error\":", id);
    } else {
        json_write(&writer, "{\"id\":null,\"error\":");
    }
    json_write_string(&writer, error);
    json_write(&writer, "}");
    send_message(setup, &writer);
}

static void send_done(setup_t *setup, long id)
{
    json_writer_t writer = begin_message(setup);
    json_write(&writer, "{\"id\":%ld,\"result\":{}}", id);
    send_message(setup, &writer);
}

static void send_event(setup_t *setup, const char *event, const char *name, const char *text)
{
    json_writer_t writer = begin_message(setup);
    json_write(&writer, "{\"event\":\"%s\",\"%s\":", event, name);
    json_write_string(&writer, text);
    json_write(&writer, "}");
    send_message(setup, &writer);
}

static void show_step(setup_t *setup, setup_step_t step, const char *path, uint32_t total)
{
    const char *slash = strrchr(path, '/');
    const char *name = slash != NULL ? slash + 1 : path;
    size_t length = strnlen(name, sizeof(setup->status.file) - 1);
    memset(setup->status.file, 0, sizeof(setup->status.file));
    memcpy(setup->status.file, name, length);
    setup->status.bytes_done = 0;
    setup->status.bytes_total = total;
    setup->status.step = step;
}

static void show_problem(setup_t *setup, const char *problem)
{
    setup->status.problem = problem;
    setup->status.step = SETUP_PROBLEM;
}

static void send_progress(setup_t *setup, uint32_t bytes, uint32_t *sent_at)
{
    uint32_t now = setup->operations.now_ms();
    if (now - *sent_at < PROGRESS_MS) {
        return;
    }
    *sent_at = now;
    json_writer_t writer = begin_message(setup);
    json_write(&writer, "{\"event\":\"progress\",\"bytes\":%" PRIu32 "}", bytes);
    send_message(setup, &writer);
}

static const char *hash_file(setup_t *setup, const uint32_t *reported, char hex[2 * SETUP_HASH_SIZE + 1])
{
    const setup_operations_t *operations = &setup->operations;
    uint32_t sent_at = operations->now_ms();
    operations->hash_start();
    const char *error;
    size_t length;
    while ((error = operations->read(setup->buffer, setup->buffer_size, &length)) == NULL && length > 0 &&
           operations->connected()) {
        operations->hash_update(setup->buffer, length);
        setup->status.bytes_done += length;
        send_progress(setup, reported != NULL ? *reported : setup->status.bytes_done, &sent_at);
    }
    uint8_t hash[SETUP_HASH_SIZE];
    operations->hash_finish(hash);
    const char *close_error = operations->close();
    for (size_t i = 0; i < sizeof(hash); i++) {
        static const char DIGITS[] = "0123456789abcdef";
        hex[2 * i] = DIGITS[hash[i] >> 4];
        hex[2 * i + 1] = DIGITS[hash[i] & 15];
    }
    hex[2 * SETUP_HASH_SIZE] = '\0';
    return error != NULL ? error : close_error;
}

static const char *read_path(setup_t *setup, int params, const char **path)
{
    *path = json_string(&setup->json, json_member(&setup->json, params, "path"));
    return *path == NULL || !setup_path_valid(*path) ? "path is not a valid file name" : NULL;
}

static void get_info(setup_t *setup, long id)
{
    static const char *const CARDS[] = {
        [SETUP_CARD_NONE] = "none",
        [SETUP_CARD_UNREADABLE] = "unreadable",
        [SETUP_CARD_READY] = "ready",
    };
    setup_card_info_t info = {0};
    setup->operations.card(&info);
    if (info.card == SETUP_CARD_NONE) {
        show_problem(setup, "There is no SD card");
    }
    json_writer_t writer = begin_message(setup);
    json_write(&writer, "{\"id\":%ld,\"result\":{\"protocol\":%d,\"firmware\":", id, SETUP_PROTOCOL);
    json_write_string(&writer, setup->firmware);
    json_write(&writer, ",\"board\":");
    json_write_string(&writer, setup->board);
    json_write(&writer, ",\"card\":\"%s\",\"size\":%" PRIu64 ",\"free\":%" PRIu64 ",\"locked\":%s", CARDS[info.card],
               info.size, info.free, setup->operations.locked() ? "true" : "false");
    if (setup->board_problem[0] != '\0') {
        json_write(&writer, ",\"board_problem\":");
        json_write_string(&writer, setup->board_problem);
    }
    json_write(&writer, "}}");
    send_message(setup, &writer);
}

static const char *format(setup_t *setup, long id)
{
    show_step(setup, SETUP_FORMATTING, "", 0);
    const char *error = setup->operations.format();
    if (error == NULL) {
        send_done(setup, id);
    }
    return error;
}

static const char *hash(setup_t *setup, int params, long id)
{
    const char *path;
    const char *error = read_path(setup, params, &path);
    bool found;
    uint32_t size;
    if (error == NULL) {
        error = setup->operations.open(path, &found, &size);
    }
    if (error != NULL) {
        return error;
    }
    uint32_t expected;
    bool differs = found && json_size(&setup->json, json_member(&setup->json, params, "size"), &expected) && expected != size;
    char hex[2 * SETUP_HASH_SIZE + 1];
    if (differs) {
        error = setup->operations.close();
    } else if (found) {
        show_step(setup, SETUP_COMPARING, path, size);
        error = hash_file(setup, NULL, hex);
    }
    if (error != NULL) {
        return error;
    }
    json_writer_t writer = begin_message(setup);
    if (differs) {
        json_write(&writer, "{\"id\":%ld,\"result\":{\"size\":%" PRIu32 ",\"sha256\":null}}", id, size);
    } else if (found) {
        json_write(&writer, "{\"id\":%ld,\"result\":{\"size\":%" PRIu32 ",\"sha256\":\"%s\"}}", id, size, hex);
    } else {
        json_write(&writer, "{\"id\":%ld,\"result\":{\"size\":null}}", id);
    }
    send_message(setup, &writer);
    return NULL;
}

static bool store(setup_t *setup, uint32_t size)
{
    uint32_t sent_at = setup->operations.now_ms();
    const char *error = NULL;
    for (uint32_t left = size; left > 0;) {
        size_t length = left < setup->buffer_size ? left : setup->buffer_size;
        if (!receive_all(setup, setup->buffer, length)) {
            return false;
        }
        left -= length;
        if (error != NULL) {
            continue;
        }
        error = setup->operations.write(setup->buffer, length);
        if (error != NULL) {
            show_problem(setup, error);
            send_event(setup, "failed", "error", error);
            continue;
        }
        setup->status.bytes_done = size - left;
        send_progress(setup, size - left, &sent_at);
    }
    return true;
}

static const char *check_and_commit(setup_t *setup, const char *path, uint32_t size, const char *expected)
{
    const setup_operations_t *operations = &setup->operations;
    const char *error = operations->close();
    bool found = false;
    uint32_t stored;
    if (error == NULL) {
        error = operations->open(SETUP_TEMPORARY, &found, &stored);
    }
    if (error != NULL || !found) {
        return error != NULL ? error : "The new file is not on the card";
    }
    show_step(setup, SETUP_CHECKING, path, size);
    char hex[2 * SETUP_HASH_SIZE + 1];
    error = hash_file(setup, &size, hex);
    if (error != NULL) {
        return error;
    }
    if (!operations->connected()) {
        return "The connection ended";
    }
    return strcmp(hex, expected) == 0 ? operations->commit(path) : "The file on the card is not what was sent";
}

static const char *write_file(setup_t *setup, int params, long id)
{
    const char *path;
    const char *error = read_path(setup, params, &path);
    if (error != NULL) {
        return error;
    }
    uint32_t size;
    if (!json_size(&setup->json, json_member(&setup->json, params, "size"), &size)) {
        return "size must be a whole number from 0 to 4294967295";
    }
    const char *expected = json_string(&setup->json, json_member(&setup->json, params, "sha256"));
    if (expected == NULL || strlen(expected) != 2 * SETUP_HASH_SIZE ||
        strspn(expected, "0123456789abcdef") != 2 * SETUP_HASH_SIZE) {
        return "sha256 must be 64 lowercase hexadecimal digits";
    }
    char path_copy[SETUP_PATH_MAX + 1], expected_copy[2 * SETUP_HASH_SIZE + 1];
    strcpy(path_copy, path);
    strcpy(expected_copy, expected);

    show_step(setup, SETUP_WRITING, path_copy, size);
    error = setup->operations.create(path_copy, size);
    if (error != NULL) {
        setup->operations.discard();
        return error;
    }
    send_done(setup, id);
    if (!store(setup, size) || setup->status.step == SETUP_PROBLEM) {
        setup->operations.discard();
        return NULL;
    }
    error = check_and_commit(setup, path_copy, size, expected_copy);
    if (error != NULL) {
        setup->operations.discard();
        show_problem(setup, error);
        send_event(setup, "failed", "error", error);
        return NULL;
    }
    setup->status.step = SETUP_CONNECTED;
    send_event(setup, "written", "path", path_copy);
    return NULL;
}

static const char *list(setup_t *setup, int params, long id)
{
    const char *path = json_string(&setup->json, json_member(&setup->json, params, "path"));
    if (path == NULL || (path[0] != '\0' && !setup_path_valid(path))) {
        return "path is not a valid directory name";
    }
    uint32_t from = 0;
    int given = json_member(&setup->json, params, "from");
    if (given != JSON_NONE && !json_size(&setup->json, given, &from)) {
        return "from must be a whole number";
    }
    size_t count = 0;
    bool more = false;
    const char *error = setup->operations.list(path, from, setup->entries, SETUP_PAGE, &count, &more);
    if (error != NULL) {
        return error;
    }
    json_writer_t writer = begin_message(setup);
    json_write(&writer, "{\"id\":%ld,\"result\":{\"entries\":[", id);
    for (size_t i = 0; i < count; i++) {
        json_write(&writer, "%s{\"name\":", i > 0 ? "," : "");
        json_write_string(&writer, setup->entries[i].name);
        json_write(&writer, ",\"size\":%" PRIu32 ",\"dir\":%s}", setup->entries[i].size,
                   setup->entries[i].is_directory ? "true" : "false");
    }
    if (more) {
        json_write(&writer, "],\"next\":%" PRIu32 "}}", from + (uint32_t)count);
    } else {
        json_write(&writer, "],\"next\":null}}");
    }
    send_message(setup, &writer);
    return NULL;
}

static const char *remove_entry(setup_t *setup, int params, long id)
{
    const char *path;
    const char *error = read_path(setup, params, &path);
    if (error == NULL) {
        error = setup->operations.remove(path);
    }
    if (error == NULL) {
        send_done(setup, id);
    }
    return error;
}

static bool handle(setup_t *setup, size_t length)
{
    long id;
    if (!json_parse(&setup->json, setup->message, length)) {
        send_error(setup, -1, "not a JSON object, or too many elements");
        return false;
    }
    if (!json_integer(&setup->json, json_member(&setup->json, 0, "id"), 0, INT32_MAX, &id)) {
        send_error(setup, -1, "id must be a non-negative integer");
        return false;
    }
    const char *method = json_string(&setup->json, json_member(&setup->json, 0, "method"));
    int params = json_member(&setup->json, 0, "params");
    const char *error = NULL;
    setup->status.step = SETUP_CONNECTED;
    if (method == NULL) {
        error = "method must be a string";
    } else if (strcmp(method, "info") == 0) {
        get_info(setup, id);
    } else if (strcmp(method, "finish") == 0) {
        setup->status.step = SETUP_DONE;
        send_done(setup, id);
        return true;
    } else if ((error = setup->operations.gate()) != NULL) {
        send_error(setup, id, error);
        return false;
    } else if (strcmp(method, "format") == 0) {
        error = format(setup, id);
    } else if (strcmp(method, "hash") == 0) {
        error = hash(setup, params, id);
    } else if (strcmp(method, "write") == 0) {
        error = write_file(setup, params, id);
    } else if (strcmp(method, "list") == 0) {
        error = list(setup, params, id);
    } else if (strcmp(method, "remove") == 0) {
        error = remove_entry(setup, params, id);
    } else {
        error = "unknown method";
    }
    if (error != NULL) {
        show_problem(setup, error);
        send_error(setup, id, error);
    } else if (setup->status.step != SETUP_PROBLEM) {
        setup->status.step = SETUP_CONNECTED;
    }
    return false;
}

bool setup_serve(setup_t *setup)
{
    setup->status.step = SETUP_CONNECTED;
    bool finished = false;
    uint8_t header[2];
    while (!finished && receive_all(setup, header, sizeof(header))) {
        size_t length = (size_t)header[0] << 8 | header[1];
        if (length == 0 || length > SETUP_MESSAGE_MAX) {
            show_problem(setup, "The browser sent something unreadable");
            send_error(setup, -1, "a message has 1 to 1024 bytes; close and open the port");
            while (setup->operations.receive(setup->buffer, setup->buffer_size) > 0) {
            }
            break;
        }
        if (!receive_all(setup, (uint8_t *)setup->message, length)) {
            break;
        }
        finished = handle(setup, length);
    }
    if (!finished) {
        setup->status.step = SETUP_WAITING;
    }
    return finished;
}
