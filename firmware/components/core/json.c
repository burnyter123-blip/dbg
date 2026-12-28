#define JSMN_STATIC
#include "json.h"

#include <ctype.h>
#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

bool json_parse(json_t *json, char *text, size_t length)
{
    jsmn_parser parser;
    jsmn_init(&parser);
    json->text = text;
    json->count = jsmn_parse(&parser, text, length, json->tokens, JSON_MAX_TOKENS);
    if (json->count < 1 || json->tokens[0].type != JSMN_OBJECT) {
        return false;
    }
    for (size_t i = json->tokens[0].end; i < length; i++) {
        if (!isspace((unsigned char)text[i])) {
            return false;
        }
    }
    return true;
}

int json_member(const json_t *json, int object, const char *name)
{
    if (object == JSON_NONE || json->tokens[object].type != JSMN_OBJECT) {
        return JSON_NONE;
    }
    size_t length = strlen(name);
    for (int i = object + 1; i + 1 < json->count; i++) {
        const jsmntok_t *token = &json->tokens[i];
        if (token->parent == object && token->type == JSMN_STRING && token->size == 1 &&
            (size_t)(token->end - token->start) == length &&
            memcmp(json->text + token->start, name, length) == 0) {
            return i + 1;
        }
    }
    return JSON_NONE;
}

int json_element(const json_t *json, int array, int index)
{
    if (array == JSON_NONE || json->tokens[array].type != JSMN_ARRAY) {
        return JSON_NONE;
    }
    for (int i = array + 1; i < json->count; i++) {
        if (json->tokens[i].parent == array && index-- == 0) {
            return i;
        }
    }
    return JSON_NONE;
}

static bool read_hex(const char *text, const char *end, uint32_t *value)
{
    if (end - text < 4) {
        return false;
    }
    *value = 0;
    for (int i = 0; i < 4; i++) {
        char c = text[i];
        if (!isxdigit((unsigned char)c)) {
            return false;
        }
        *value = *value << 4 | (uint32_t)(isdigit((unsigned char)c) ? c - '0' : (c | 0x20) - 'a' + 10);
    }
    return true;
}

static char *write_utf8(char *out, uint32_t c)
{
    if (c < 0x80) {
        *out++ = (char)c;
    } else if (c < 0x800) {
        *out++ = (char)(0xc0 | c >> 6);
        *out++ = (char)(0x80 | (c & 0x3f));
    } else if (c < 0x10000) {
        *out++ = (char)(0xe0 | c >> 12);
        *out++ = (char)(0x80 | (c >> 6 & 0x3f));
        *out++ = (char)(0x80 | (c & 0x3f));
    } else {
        *out++ = (char)(0xf0 | c >> 18);
        *out++ = (char)(0x80 | (c >> 12 & 0x3f));
        *out++ = (char)(0x80 | (c >> 6 & 0x3f));
        *out++ = (char)(0x80 | (c & 0x3f));
    }
    return out;
}

static const char *read_unicode_escape(const char *in, const char *end, uint32_t *c)
{
    if (!read_hex(in, end, c)) {
        return NULL;
    }
    in += 4;
    if (*c >= 0xd800 && *c < 0xdc00) {
        uint32_t low;
        if (end - in < 6 || in[0] != '\\' || in[1] != 'u' || !read_hex(in + 2, end, &low) ||
            low < 0xdc00 || low > 0xdfff) {
            return NULL;
        }
        *c = 0x10000 + ((*c - 0xd800) << 10) + (low - 0xdc00);
        return in + 6;
    }
    bool lone_surrogate = *c >= 0xdc00 && *c < 0xe000;
    return *c == 0 || lone_surrogate ? NULL : in;
}

char *json_string(json_t *json, int token)
{
    if (token == JSON_NONE || json->tokens[token].type != JSMN_STRING) {
        return NULL;
    }
    char *start = json->text + json->tokens[token].start;
    const char *end = json->text + json->tokens[token].end;
    const char *in = start;
    char *out = start;
    while (in < end) {
        if ((unsigned char)*in < 0x20) {
            return NULL;
        }
        if (*in != '\\') {
            *out++ = *in++;
            continue;
        }
        in++;
        char escape = *in++;
        switch (escape) {
        case 'b': *out++ = '\b'; break;
        case 'f': *out++ = '\f'; break;
        case 'n': *out++ = '\n'; break;
        case 'r': *out++ = '\r'; break;
        case 't': *out++ = '\t'; break;
        case 'u': {
            uint32_t c;
            in = read_unicode_escape(in, end, &c);
            if (in == NULL) {
                return NULL;
            }
            out = write_utf8(out, c);
            break;
        }
        default: *out++ = escape; break;
        }
    }
    *out = '\0';
    return start;
}

bool json_is(const json_t *json, int token, const char *literal)
{
    if (token == JSON_NONE || json->tokens[token].type != JSMN_PRIMITIVE) {
        return false;
    }
    const jsmntok_t *found = &json->tokens[token];
    size_t length = strlen(literal);
    return (size_t)(found->end - found->start) == length && memcmp(json->text + found->start, literal, length) == 0;
}

bool json_integer(const json_t *json, int token, long minimum, long maximum, long *value)
{
    if (token == JSON_NONE || json->tokens[token].type != JSMN_PRIMITIVE) {
        return false;
    }
    char digits[24];
    size_t length = json->tokens[token].end - json->tokens[token].start;
    if (length >= sizeof(digits)) {
        return false;
    }
    memcpy(digits, json->text + json->tokens[token].start, length);
    digits[length] = '\0';
    char *rest;
    errno = 0;
    *value = strtol(digits, &rest, 10);
    return errno == 0 && *rest == '\0' && *value >= minimum && *value <= maximum;
}

bool json_size(const json_t *json, int token, uint32_t *value)
{
    if (token == JSON_NONE || json->tokens[token].type != JSMN_PRIMITIVE) {
        return false;
    }
    const char *digit = json->text + json->tokens[token].start, *end = json->text + json->tokens[token].end;
    uint64_t sum = 0;
    if (digit == end || end - digit > 10 || (*digit == '0' && end - digit > 1)) {
        return false;
    }
    for (; digit < end; digit++) {
        if (*digit < '0' || *digit > '9') {
            return false;
        }
        sum = sum * 10 + (uint64_t)(*digit - '0');
    }
    *value = (uint32_t)sum;
    return sum <= UINT32_MAX;
}

void json_write(json_writer_t *writer, const char *format, ...)
{
    size_t room = writer->capacity - writer->length;
    va_list arguments;
    va_start(arguments, format);
    int length = vsnprintf(writer->data + writer->length, room, format, arguments);
    va_end(arguments);
    if (length < 0 || (size_t)length >= room) {
        writer->overflow = true;
        return;
    }
    writer->length += (size_t)length;
}

void json_write_string(json_writer_t *writer, const char *text)
{
    json_write(writer, "\"");
    for (; *text != '\0'; text++) {
        unsigned char c = (unsigned char)*text;
        if (c == '"' || c == '\\') {
            json_write(writer, "\\%c", c);
        } else if (c < 0x20) {
            json_write(writer, "\\u%04x", c);
        } else {
            json_write(writer, "%c", c);
        }
    }
    json_write(writer, "\"");
}
