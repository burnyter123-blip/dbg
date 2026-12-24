#include "check.h"
#include "setup.h"

/* A browser whose bytes are all known in advance, and a card in memory. */

#define FILES 4
#define CONTENT_MAX 5000

typedef struct {
    char path[SETUP_PATH_MAX + 1];
    uint8_t content[CONTENT_MAX];
    size_t size;
} file_t;

static file_t files[FILES], temporary;
static bool temporary_exists;
static const file_t *open_file;
static size_t position;
static setup_card_info_t card;
static size_t broken_after;
static bool damages;
static const char *format_problem;
static uint32_t clock_ms;
static uint32_t hash_state;
static size_t largest_write;

static uint8_t input[40000];
static size_t input_length, input_position;
static char output[4000];

static setup_t setup;
static uint8_t buffer[512];

static size_t receive(uint8_t *data, size_t capacity)
{
    /* In pieces that fit nothing. */
    size_t length = 1 + (input_position * 7) % 61;
    length = length < capacity ? length : capacity;
    length = length < input_length - input_position ? length : input_length - input_position;
    memcpy(data, input + input_position, length);
    input_position += length;
    return length;
}

static bool connected(void)
{
    return true;
}

/* Checks the framing and keeps the text, one message per line. */
static void send(const uint8_t *data, size_t length)
{
    CHECK(length > 2 && length == 2 + (size_t)(data[0] << 8 | data[1]) && length <= 2 + SETUP_MESSAGE_MAX);
    size_t used = strlen(output);
    CHECK(used + length < sizeof(output));
    memcpy(output + used, data + 2, length - 2);
    strcpy(output + used + length - 2, "\n");
}

static uint32_t now_ms(void)
{
    return clock_ms;
}

static void get_card(setup_card_info_t *info)
{
    *info = card;
}

static const char *format(void)
{
    if (format_problem == NULL) {
        memset(files, 0, sizeof(files));
        card.card = SETUP_CARD_READY;
        card.free = card.size;
    }
    return format_problem;
}

static file_t *find(const char *path)
{
    for (int i = 0; i < FILES; i++) {
        if (strcmp(files[i].path, path) == 0) {
            return &files[i];
        }
    }
    return NULL;
}

static const char *open_for_reading(const char *path, bool *found, uint32_t *size)
{
    CHECK(open_file == NULL);
    open_file = strcmp(path, SETUP_TEMPORARY) == 0 ? &temporary : find(path);
    *found = open_file != NULL;
    *size = *found ? (uint32_t)open_file->size : 0;
    position = 0;
    return NULL;
}

static const char *read_piece(uint8_t *data, size_t capacity, size_t *length)
{
    size_t left = open_file->size - position;
    *length = left < capacity ? left : capacity;
    memcpy(data, open_file->content + position, *length);
    position += *length;
    clock_ms += 200;
    return NULL;
}

static const char *create(const char *path, uint32_t size)
{
    CHECK(open_file == NULL && setup_path_valid(path));
    if (size > card.free) {
        return "no space";
    }
    temporary = (file_t){0};
    temporary_exists = true;
    open_file = &temporary;
    return NULL;
}

static const char *write_piece(const uint8_t *data, size_t length)
{
    if (temporary.size + length > broken_after) {
        return "removed";
    }
    largest_write = length > largest_write ? length : largest_write;
    CHECK(temporary.size + length <= CONTENT_MAX);
    memcpy(temporary.content + temporary.size, data, length);
    if (damages) {
        temporary.content[temporary.size] ^= 1;
    }
    temporary.size += length;
    clock_ms += 200;
    return NULL;
}

static const char *close_file(void)
{
    open_file = NULL;
    return NULL;
}

static const char *commit(const char *path)
{
    CHECK(open_file == NULL && temporary_exists);
    file_t *place = find(path) != NULL ? find(path) : find("");
    CHECK(place != NULL);
    *place = temporary;
    strcpy(place->path, path);
    temporary_exists = false;
    return NULL;
}

static void discard(void)
{
    open_file = NULL;
    temporary_exists = false;
}

/* Not SHA-256, which the core does not care about. */
static void hash_start(void)
{
    hash_state = 1;
}

static void hash_update(const uint8_t *data, size_t length)
{
    for (size_t i = 0; i < length; i++) {
        hash_state = hash_state * 31 + data[i];
    }
}

static void hash_finish(uint8_t hash[SETUP_HASH_SIZE])
{
    for (int i = 0; i < SETUP_HASH_SIZE; i++) {
        hash[i] = (uint8_t)(hash_state >> i % 4 * 8);
    }
}

static const char *hash_of(const uint8_t *data, size_t length)
{
    static char hex[2 * SETUP_HASH_SIZE + 1];
    uint8_t hash[SETUP_HASH_SIZE];
    hash_start();
    hash_update(data, length);
    hash_finish(hash);
    for (int i = 0; i < SETUP_HASH_SIZE; i++) {
        snprintf(hex + 2 * i, 3, "%02x", hash[i]);
    }
    return hex;
}

static void reset(void)
{
    memset(files, 0, sizeof(files));
    temporary_exists = false;
    open_file = NULL;
    card = (setup_card_info_t){.card = SETUP_CARD_READY, .size = 64000000000, .free = 4000};
    broken_after = SIZE_MAX;
    damages = false;
    format_problem = NULL;
    input_length = 0;
    memset(&setup, 0, sizeof(setup));
    setup.operations = (setup_operations_t){
        .receive = receive, .send = send, .connected = connected, .now_ms = now_ms, .card = get_card,
        .format = format, .open = open_for_reading, .read = read_piece, .create = create, .write = write_piece,
        .close = close_file, .commit = commit, .discard = discard, .hash_start = hash_start,
        .hash_update = hash_update, .hash_finish = hash_finish};
    setup.firmware = "0.1.0";
    setup.board = "Board";
    setup.board_problem = "";
    setup.buffer = buffer;
    setup.buffer_size = sizeof(buffer);
}

static void put(const void *data, size_t length)
{
    CHECK(input_length + length <= sizeof(input));
    memcpy(input + input_length, data, length);
    input_length += length;
}

static void ask(const char *json)
{
    size_t length = strlen(json);
    put((const uint8_t[]){(uint8_t)(length >> 8), (uint8_t)length}, 2);
    put(json, length);
}

static void ask_write(const char *path, size_t size, const char *hash)
{
    char json[300];
    snprintf(json, sizeof(json), "{\"id\":7,\"method\":\"write\",\"params\":{\"path\":\"%s\",\"size\":%zu,\"sha256\":\"%s\"}}",
             path, size, hash);
    ask(json);
}

/* One connection with everything that was put; it ends after the last byte. */
static bool serve(void)
{
    input_position = 0;
    output[0] = '\0';
    bool finished = setup_serve(&setup);
    input_length = 0;
    CHECK(open_file == NULL && !temporary_exists);
    return finished;
}

static void expect(const char *expected)
{
    CHECK(!serve());
    CHECK_TEXT(output, expected);
    CHECK(setup.status.step == SETUP_WAITING);
}

static const uint8_t *content(size_t length)
{
    static uint8_t bytes[CONTENT_MAX];
    for (size_t i = 0; i < length; i++) {
        /* Looks like framing and JSON. */
        bytes[i] = (uint8_t)("\0\x02{}"[i % 4] ^ (i / 256));
    }
    return bytes;
}

static void test_paths(void)
{
    const char *valid[] = {"a", "rdbg.exe", "images/rescue.img", "a/b/c", ".hidden", "A-b_9.x"};
    for (size_t i = 0; i < sizeof(valid) / sizeof(valid[0]); i++) {
        CHECK(setup_path_valid(valid[i]));
    }
    const char *invalid[] = {"",     "/a",  "a/",  "a//b", ".",    "..",  "../a", "a/../b", "a/.", "a\\b", "a b",
                             "a:b", "\xc3\xa4", "0:/a", "a.",   "a?",  "a*",   "RDBG-setup.tmp", "rdbg-setup.tmp"};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        CHECK(!setup_path_valid(invalid[i]));
    }
    char path[SETUP_PATH_MAX + 2];
    memset(path, 'a', sizeof(path));
    path[SETUP_PATH_MAX + 1] = '\0';
    CHECK(!setup_path_valid(path));
    path[SETUP_PATH_MAX] = '\0';
    CHECK(setup_path_valid(path));
}

static void test_info(void)
{
    reset();
    ask("{\"id\":1,\"method\":\"info\",\"params\":{}}");
    expect("{\"id\":1,\"result\":{\"firmware\":\"0.1.0\",\"board\":\"Board\",\"card\":\"ready\",\"size\":64000000000,"
           "\"free\":4000}}\n");
    card = (setup_card_info_t){0};
    setup.board_problem = "button is \"missing\"";
    ask("{\"id\":2,\"method\":\"info\"}");
    expect("{\"id\":2,\"result\":{\"firmware\":\"0.1.0\",\"board\":\"Board\",\"card\":\"none\",\"size\":0,\"free\":0,"
           "\"board_problem\":\"button is \\\"missing\\\"\"}}\n");
    /* The longest answer fits. */
    char name[41], problem[96];
    memset(name, 1, sizeof(name));
    memset(problem, '"', sizeof(problem));
    name[40] = problem[95] = '\0';
    setup.board = name;
    setup.board_problem = problem;
    ask("{\"id\":2147483647,\"method\":\"info\"}");
    serve();
    CHECK(strstr(output, "board_problem") != NULL);
}

static void test_requests(void)
{
    reset();
    ask("{\"id\":1,\"method\":\"reboot\"}");
    ask("{\"id\":2}");
    ask("{\"method\":\"info\"}");
    ask("nonsense");
    ask("{\"id\":3,\"method\":\"hash\"}");
    ask("{\"id\":4,\"method\":\"hash\",\"params\":{\"path\":\"../secret\"}}");
    ask("{\"id\":5,\"method\":\"hash\",\"params\":{\"path\":\"missing\"}}");
    expect("{\"id\":1,\"error\":\"unknown method\"}\n"
           "{\"id\":2,\"error\":\"method must be a string\"}\n"
           "{\"id\":null,\"error\":\"id must be a non-negative integer\"}\n"
           "{\"id\":null,\"error\":\"not a JSON object, or too many elements\"}\n"
           "{\"id\":3,\"error\":\"path is not a valid file name\"}\n"
           "{\"id\":4,\"error\":\"path is not a valid file name\"}\n"
           "{\"id\":5,\"result\":{\"size\":null}}\n");
}

static void test_broken_length(void)
{
    const uint8_t lengths[][2] = {{0, 0}, {4, 1}, {0xff, 0xff}};
    for (size_t i = 0; i < 3; i++) {
        reset();
        put(lengths[i], 2);
        /* Not understood any more, whatever it is. */
        ask("{\"id\":1,\"method\":\"format\"}");
        ask("{\"id\":2,\"method\":\"finish\"}");
        expect("{\"id\":null,\"error\":\"a message has 1 to 1024 bytes; close and open the port\"}\n");
        /* The next connection is a fresh start. */
        ask("{\"id\":3,\"method\":\"hash\",\"params\":{\"path\":\"a\"}}");
        expect("{\"id\":3,\"result\":{\"size\":null}}\n");
    }
    reset();
    char longest[SETUP_MESSAGE_MAX + 1];
    memset(longest, ' ', sizeof(longest));
    memcpy(longest, "{\"id\":1,\"method\":\"x\"}", 21);
    longest[SETUP_MESSAGE_MAX] = '\0';
    ask(longest);
    expect("{\"id\":1,\"error\":\"unknown method\"}\n");
}

static void test_write(void)
{
    /* Around the size of the buffer, and an empty file. */
    const size_t sizes[] = {0, 1, 511, 512, 513, 1024};
    for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) {
        reset();
        const uint8_t *bytes = content(sizes[i]);
        ask_write("images/a.img", sizes[i], hash_of(bytes, sizes[i]));
        put(bytes, sizes[i]);
        expect("{\"id\":7,\"result\":{}}\n{\"event\":\"written\",\"path\":\"images/a.img\"}\n");
        CHECK(files[0].size == sizes[i] && memcmp(files[0].content, bytes, sizes[i]) == 0);
    }
    /* In whole buffers, which the card writes fastest. */
    CHECK(largest_write == sizeof(buffer));
}

static void test_write_requests(void)
{
    reset();
    const char *hash = hash_of(content(10), 10);
    ask_write("..", 10, hash);
    ask_write("a", 4001, hash);
    ask_write("a", 10, "abc");
    ask_write("a", 3000000000, hash);
    ask("{\"id\":8,\"method\":\"write\",\"params\":{\"path\":\"a\",\"size\":-1}}");
    expect("{\"id\":7,\"error\":\"path is not a valid file name\"}\n"
           "{\"id\":7,\"error\":\"no space\"}\n"
           "{\"id\":7,\"error\":\"sha256 must be 64 lowercase hexadecimal digits\"}\n"
           "{\"id\":7,\"error\":\"size must be a whole number from 0 to 2147483647\"}\n"
           "{\"id\":8,\"error\":\"size must be a whole number from 0 to 2147483647\"}\n");
}

static void put_old_file(void)
{
    strcpy(files[0].path, "a");
    files[0].size = 3;
}

static void test_wrong_content(void)
{
    reset();
    put_old_file();
    ask_write("a", 600, hash_of(content(599), 599));
    put(content(600), 600);
    ask("{\"id\":8,\"method\":\"hash\",\"params\":{\"path\":\"b\"}}");
    const char *failed = "{\"id\":7,\"result\":{}}\n"
                         "{\"event\":\"failed\",\"error\":\"The file on the card is not what was sent\"}\n"
                         "{\"id\":8,\"result\":{\"size\":null}}\n";
    expect(failed);
    CHECK(files[0].size == 3);
    /* What counts is what the card gives back. */
    damages = true;
    ask_write("a", 600, hash_of(content(600), 600));
    put(content(600), 600);
    ask("{\"id\":8,\"method\":\"hash\",\"params\":{\"path\":\"b\"}}");
    expect(failed);
    CHECK(files[0].size == 3);
}

static void test_card_removed(void)
{
    reset();
    put_old_file();
    broken_after = 1000;
    ask_write("a", 3000, hash_of(content(3000), 3000));
    put(content(3000), 3000);
    /* The rest of the file was swallowed, so this is understood. */
    ask("{\"id\":8,\"method\":\"hash\",\"params\":{\"path\":\"b\"}}");
    expect("{\"id\":7,\"result\":{}}\n{\"event\":\"failed\",\"error\":\"removed\"}\n{\"id\":8,\"result\":{\"size\":null}}\n");
    CHECK(files[0].size == 3);
}

/* The browser closes the port after every possible number of bytes. */
static void test_closed_at_any_time(void)
{
    reset();
    ask_write("a", 700, hash_of(content(700), 700));
    put(content(700), 700);
    size_t complete = input_length;
    for (size_t end = 0; end < complete; end++) {
        put_old_file();
        input_length = end;
        CHECK(!serve());
        CHECK(strstr(output, "written") == NULL && files[0].size == 3);
        input_length = 0;
        ask("{\"id\":3,\"method\":\"hash\",\"params\":{\"path\":\"b\"}}");
        expect("{\"id\":3,\"result\":{\"size\":null}}\n");
        ask_write("a", 700, hash_of(content(700), 700));
        put(content(700), 700);
    }
    CHECK(!serve());
    CHECK(files[0].size == 700);
}

static void test_format(void)
{
    reset();
    put_old_file();
    format_problem = "too small";
    ask("{\"id\":1,\"method\":\"format\",\"params\":{}}");
    expect("{\"id\":1,\"error\":\"too small\"}\n");
    CHECK(files[0].size == 3);
    format_problem = NULL;
    ask("{\"id\":1,\"method\":\"format\",\"params\":{}}");
    expect("{\"id\":1,\"result\":{}}\n");
    CHECK(files[0].size == 0);
}

static void test_session(void)
{
    reset();
    card = (setup_card_info_t){.card = SETUP_CARD_UNREADABLE, .size = 5000};
    char expected[1000];
    char hash[2 * SETUP_HASH_SIZE + 1];
    strcpy(hash, hash_of(content(3000), 3000));
    ask("{\"id\":1,\"method\":\"info\",\"params\":{}}");
    ask("{\"id\":2,\"method\":\"format\",\"params\":{}}");
    ask("{\"id\":3,\"method\":\"hash\",\"params\":{\"path\":\"images/rescue.img\"}}");
    ask_write("images/rescue.img", 3000, hash);
    put(content(3000), 3000);
    /* Sent without waiting for the end of the write. */
    ask("{\"id\":8,\"method\":\"hash\",\"params\":{\"path\":\"images/rescue.img\"}}");
    ask("{\"id\":9,\"method\":\"finish\",\"params\":{}}");
    CHECK(serve());
    snprintf(expected, sizeof(expected),
             "{\"id\":1,\"result\":{\"firmware\":\"0.1.0\",\"board\":\"Board\",\"card\":\"unreadable\",\"size\":5000,\"free\":0}}\n"
             "{\"id\":2,\"result\":{}}\n"
             "{\"id\":3,\"result\":{\"size\":null}}\n"
             "{\"id\":7,\"result\":{}}\n"
             "{\"event\":\"progress\",\"bytes\":1536}\n"
             "{\"event\":\"progress\",\"bytes\":3000}\n"
             /* Reading back. */
             "{\"event\":\"progress\",\"bytes\":3000}\n"
             "{\"event\":\"progress\",\"bytes\":3000}\n"
             "{\"event\":\"written\",\"path\":\"images/rescue.img\"}\n"
             "{\"event\":\"progress\",\"bytes\":1536}\n"
             "{\"event\":\"progress\",\"bytes\":3000}\n"
             "{\"id\":8,\"result\":{\"size\":3000,\"sha256\":\"%s\"}}\n"
             "{\"id\":9,\"result\":{}}\n",
             hash);
    CHECK_TEXT(output, expected);
    CHECK(setup.status.step == SETUP_DONE);
}

/* Random bytes must never break anything. */
static void test_damaged(void)
{
    srand(1);
    for (int i = 0; i < 50000; i++) {
        reset();
        ask_write("a", 100, hash_of(content(100), 100));
        put(content(100), 100);
        ask("{\"id\":8,\"method\":\"hash\",\"params\":{\"path\":\"a\"}}");
        for (int j = 1 + rand() % 3; j > 0; j--) {
            input[(size_t)rand() % input_length] = (uint8_t)rand();
        }
        serve();
    }
}

int main(void)
{
    RUN(test_paths);
    RUN(test_info);
    RUN(test_requests);
    RUN(test_broken_length);
    RUN(test_write);
    RUN(test_write_requests);
    RUN(test_wrong_content);
    RUN(test_card_removed);
    RUN(test_closed_at_any_time);
    RUN(test_format);
    RUN(test_session);
    RUN(test_damaged);
}
