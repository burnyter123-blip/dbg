/* What the loading screen and the interface share: the frame buffer, the
 * colours and the letters. Everything is drawn into a page in memory first, and
 * show() copies what has changed to the screen. */
#ifndef DRAWING_H
#define DRAWING_H
#include <stdbool.h>
#include <stdint.h>

#define PAGE 0x111111
#define SIDE 0x171717
#define CHOSEN 0x262626
#define TRACK 0x2c2c2c
#define FAINT 0x8e8e8e
#define MUTE 0xb0b0b0
#define INK 0xfafafa
#define GOOD 0x4cc38a
#define WARN 0xf0b65a
#define BAD 0xff8a80
/* The kinds of partitions; checked against the page and for colour blindness. */
#define WINDOWS 0x338ced
#define LINUX 0xe24d8b

struct letter {
    uint16_t code;
    uint8_t advance;
    int x;
};
struct face {
    const unsigned char *pixels;
    int width, height, count;
    const struct letter *letters;
};
struct picture {
    const unsigned char *alpha;
    int width, height;
};

/* The size of the screen, and how many of its pixels make one of the layout. */
extern int width, height, scale;
extern uint32_t *page;

bool open_screen(void);
void show(void);
/* The screen shows something else now; the next show() writes all of it. */
void forget_screen(void);

/* The screen already shows the page; the next show() writes only what differs. */
void trust_screen(void);

/* Nothing is drawn outside of these rows until the next call. */
void clip(int top, int bottom);
void blend(int x, int y, uint32_t color, int alpha);
void fill(int x, int y, int columns, int rows, uint32_t color);
void fill_round(double x, double y, double columns, double rows, double radius, uint32_t color);
void draw_ring(double x, double y, double columns, double rows, double radius, double line, uint32_t color);
/* A part of a circle with round ends, clockwise in turns: 0 is at the top, .25 at
 * the right. The radius goes to the middle of the line. */
void draw_arc(double x, double y, double radius, double line, double from, double to, uint32_t color);
void draw_picture(const struct picture *picture, int x, int y, uint32_t color);
/* The picture in another size. */
void draw_scaled(const struct picture *picture, double x, double y, double columns, uint32_t color);

/* Reads one letter of UTF-8 and moves on; 0xfffd stands for a broken one. */
unsigned next_letter(const char **words);
int text_width(const char *words, const struct face *face);
/* These return where the next letter would begin. */
int draw_text(const char *words, const struct face *face, int x, int y, uint32_t color);
int draw_text_within(const char *words, const struct face *face, int x, int y, int columns, uint32_t color);
void draw_centered(const char *words, const struct face *face, int y, uint32_t color);

struct loading {
    const struct picture *logo;
    const struct face *large, *small;
    double percent;
    const char *status, *detail;
};
#define LOADING_LOGO_TOP (height / 2 - 96 * scale)
/* The loading screen, which the interface takes over from. */
void draw_loading(const struct loading *loading, bool with_logo);
#endif
