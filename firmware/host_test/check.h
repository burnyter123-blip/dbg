#pragma once

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition)                                                        \
    do {                                                                        \
        if (!(condition)) {                                                     \
            fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition);     \
            exit(1);                                                            \
        }                                                                       \
    } while (0)

#define CHECK_TEXT(actual, expected)                                                                  \
    do {                                                                                              \
        const char *actual_ = (actual), *expected_ = (expected);                                      \
        if (strcmp(actual_, expected_) != 0) {                                                        \
            fprintf(stderr, "%s:%d:\n  got  %s\n  want %s\n", __FILE__, __LINE__, actual_, expected_); \
            exit(1);                                                                                  \
        }                                                                                             \
    } while (0)

#define RUN(test)              \
    do {                       \
        test();                \
        printf("ok " #test "\n"); \
    } while (0)
