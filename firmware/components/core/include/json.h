#pragma once

#include <stdbool.h>
#include <stddef.h>

/* json.c defines JSMN_STATIC to get the implementation as well. */
#ifndef JSMN_STATIC
#define JSMN_HEADER
#endif
#define JSMN_STRICT
#define JSMN_PARENT_LINKS
#include "../vendor/jsmn.h"

/* Enough for a payload of 32 steps. */
#define JSON_MAX_TOKENS 192
#define JSON_NONE (-1)

typedef struct {
    char *text;
    int count;
    jsmntok_t tokens[JSON_MAX_TOKENS];
} json_t;

bool json_parse(json_t *json, char *text, size_t length);
int json_member(const json_t *json, int object, const char *name);
int json_element(const json_t *json, int array, int index);
/* Decodes the string in place: call it once per token. */
char *json_string(json_t *json, int token);
bool json_integer(const json_t *json, int token, long minimum, long maximum, long *value);

typedef struct {
    char *data;
    size_t capacity;
    size_t length;
    bool overflow;
} json_writer_t;

void json_write(json_writer_t *writer, const char *format, ...) __attribute__((format(printf, 2, 3)));
void json_write_string(json_writer_t *writer, const char *text);
