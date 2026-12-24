#pragma once

#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>

/* json.c defines JSMN_STATIC to get the implementation as well. */
#ifndef JSMN_STATIC
#define JSMN_HEADER
#endif
#define JSMN_STRICT
#define JSMN_PARENT_LINKS
#include "../vendor/jsmn.h"

/* Reading: a fixed number of tokens and no allocation. */

/* Enough for a payload of 32 steps. */
#define JSON_MAX_TOKENS 192
#define JSON_NONE (-1)

typedef struct {
    char *text;
    int count;
    jsmntok_t tokens[JSON_MAX_TOKENS];
} json_t;

/* The text must be a single object. It is modified by json_string(). */
bool json_parse(json_t *json, char *text, size_t length);
/* Token of the named member, or JSON_NONE. `object` may be JSON_NONE. */
int json_member(const json_t *json, int object, const char *name);
int json_element(const json_t *json, int array, int index);
/* The unescaped, terminated string, decoded in place: call it once per token.
 * NULL if the token is not a valid string. */
char *json_string(json_t *json, int token);
bool json_integer(const json_t *json, int token, long minimum, long maximum, long *value);

/* Writing. After an overflow the text is incomplete and `overflow` is set. */

typedef struct {
    char *data;
    size_t capacity;
    size_t length;
    bool overflow;
} json_writer_t;

void json_write(json_writer_t *writer, const char *format, ...) __attribute__((format(printf, 2, 3)));
void json_write_string(json_writer_t *writer, const char *text);
