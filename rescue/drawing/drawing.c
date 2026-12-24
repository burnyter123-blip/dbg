#include "drawing.h"
#include <fcntl.h>
#include <linux/fb.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>

int width, height, scale;
uint32_t *page;

static struct fb_var_screeninfo mode;
static struct fb_fix_screeninfo memory;
static unsigned char *frame_buffer, *line;
static uint32_t *shown;
static int clip_top, clip_bottom;

bool open_screen(void)
{
    int device = open("/dev/fb0", O_RDWR | O_CLOEXEC);
    if (device < 0 || ioctl(device, FBIOGET_VSCREENINFO, &mode) || ioctl(device, FBIOGET_FSCREENINFO, &memory)) {
        return false;
    }
    /* True colours in up to eight bits each; anything else keeps its messages. */
    if (mode.bits_per_pixel < 16 || mode.bits_per_pixel > 32 || mode.red.length > 8 || mode.green.length > 8 ||
        mode.blue.length > 8 || memory.visual != FB_VISUAL_TRUECOLOR) {
        return false;
    }
    width = mode.xres;
    height = mode.yres;
    scale = height >= 1300 ? 2 : 1;
    frame_buffer = mmap(NULL, memory.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, device, 0);
    page = malloc(width * height * sizeof(*page));
    shown = malloc(width * height * sizeof(*shown));
    line = malloc(width * sizeof(uint32_t));
    if (frame_buffer == MAP_FAILED || page == NULL || shown == NULL || line == NULL || width < 640) {
        return false;
    }
    clip(0, height);
    forget_screen();
    return true;
}

void forget_screen(void)
{
    /* No colour of the page has its upper bits set. */
    memset(shown, 0xff, width * height * sizeof(*shown));
}

void trust_screen(void)
{
    memcpy(shown, page, width * height * sizeof(*shown));
}

static uint32_t value_of(uint32_t color)
{
    return (color >> 16 & 255) >> (8 - mode.red.length) << mode.red.offset |
           (color >> 8 & 255) >> (8 - mode.green.length) << mode.green.offset |
           (color & 255) >> (8 - mode.blue.length) << mode.blue.offset;
}

static void show_part(int row, int from, int to)
{
    int bytes = mode.bits_per_pixel / 8;
    for (int x = from; x < to; x++) {
        uint32_t value = value_of(page[row * width + x]);
        memcpy(line + (x - from) * bytes, &value, bytes);
    }
    memcpy(frame_buffer + row * memory.line_length + from * bytes, line, (to - from) * bytes);
    memcpy(&shown[row * width + from], &page[row * width + from], (to - from) * sizeof(*page));
}

void show(void)
{
    for (int row = 0; row < height; row++) {
        const uint32_t *now = &page[row * width], *before = &shown[row * width];
        if (memcmp(now, before, width * sizeof(*now)) == 0) {
            continue;
        }
        int from = 0, to = width;
        while (now[from] == before[from]) {
            from++;
        }
        while (now[to - 1] == before[to - 1]) {
            to--;
        }
        show_part(row, from, to);
    }
}

void clip(int top, int bottom)
{
    clip_top = top < 0 ? 0 : top;
    clip_bottom = bottom > height ? height : bottom;
}

void blend(int x, int y, uint32_t color, int alpha)
{
    if (x < 0 || y < clip_top || x >= width || y >= clip_bottom || alpha <= 0) {
        return;
    }
    uint32_t *pixel = &page[y * width + x], mixed = 0;
    for (int shift = 0; shift < 24; shift += 8) {
        int below = *pixel >> shift & 255, above = color >> shift & 255;
        mixed |= (uint32_t)(below + (above - below) * alpha / 255) << shift;
    }
    *pixel = mixed;
}

void fill(int x, int y, int columns, int rows, uint32_t color)
{
    int right = x + columns < width ? x + columns : width, bottom = y + rows < clip_bottom ? y + rows : clip_bottom;
    for (int row = y > clip_top ? y : clip_top; row < bottom; row++) {
        for (int column = x > 0 ? x : 0; column < right; column++) {
            page[row * width + column] = color;
        }
    }
}

/* How much of a pixel lies in the shape, from 0 to 1. */
static double inside(double x, double y, double columns, double rows, double radius)
{
    double across = fabs(x - columns / 2) - columns / 2 + radius, down = fabs(y - rows / 2) - rows / 2 + radius;
    double corner = hypot(fmax(across, 0), fmax(down, 0)), distance = corner + fmin(fmax(across, down), 0) - radius;
    return fmin(fmax(.5 - distance, 0), 1);
}

/* The middle of a shape, where no pixel lies on an edge or in a corner. */
struct middle {
    int left, right, top, bottom;
};

static struct middle middle_of(double x, double y, double columns, double rows, double radius, double thick)
{
    return (struct middle){ceil(x + radius), floor(x + columns - radius), ceil(y + thick) + 1, floor(y + rows - thick) - 1};
}

/* The next column that has to be looked at. */
static int skip(const struct middle *middle, int column, int row)
{
    bool in_it = row >= middle->top && row < middle->bottom && column == middle->left && middle->right > column;
    return in_it ? middle->right : column;
}

void fill_round(double x, double y, double columns, double rows, double radius, uint32_t color)
{
    struct middle middle = middle_of(x, y, columns, rows, radius, 0);
    fill(middle.left, middle.top, middle.right - middle.left, middle.bottom - middle.top, color);
    for (int row = floor(y); row < y + rows; row++) {
        for (int column = floor(x); (column = skip(&middle, column, row)) < x + columns; column++) {
            blend(column, row, color, 255 * inside(column + .5 - x, row + .5 - y, columns, rows, radius));
        }
    }
}

void draw_ring(double x, double y, double columns, double rows, double radius, double thick, uint32_t color)
{
    struct middle middle = middle_of(x, y, columns, rows, radius, thick);
    for (int row = floor(y); row < y + rows; row++) {
        for (int column = floor(x); (column = skip(&middle, column, row)) < x + columns; column++) {
            double across = column + .5 - x, down = row + .5 - y;
            double hole = inside(across - thick, down - thick, columns - 2 * thick, rows - 2 * thick, radius - thick);
            blend(column, row, color, 255 * (inside(across, down, columns, rows, radius) - hole));
        }
    }
}

void draw_arc(double x, double y, double radius, double line, double from, double to, uint32_t color)
{
    double outer = radius + line / 2 + 1, inner = radius - line / 2 - 1;
    double start_x = x + radius * sin(from * 2 * M_PI), start_y = y - radius * cos(from * 2 * M_PI);
    double end_x = x + radius * sin(to * 2 * M_PI), end_y = y - radius * cos(to * 2 * M_PI);
    for (int row = floor(y - outer); row <= y + outer; row++) {
        for (int column = floor(x - outer); column <= x + outer; column++) {
            double across = column + .5 - x, down = row + .5 - y, away = hypot(across, down);
            if (away < inner || away > outer) {
                continue;
            }
            double turn = atan2(across, -down) / (2 * M_PI);
            turn += turn < 0;
            bool within = (turn >= from && turn <= to) || (turn + 1 >= from && turn + 1 <= to);
            double distance = within ? fabs(away - radius) : fmin(hypot(column + .5 - start_x, row + .5 - start_y),
                                                                 hypot(column + .5 - end_x, row + .5 - end_y));
            blend(column, row, color, 255 * fmin(fmax(line / 2 + .5 - distance, 0), 1));
        }
    }
}

void draw_picture(const struct picture *picture, int x, int y, uint32_t color)
{
    for (int i = 0; i < picture->width * picture->height; i++) {
        blend(x + i % picture->width, y + i / picture->width, color, picture->alpha[i]);
    }
}

/* The average of the pixels that become one. */
static int average(const struct picture *picture, double left, double top, double step)
{
    int sum = 0, count = 0;
    for (int y = top; y < top + step && y < picture->height; y++) {
        for (int x = left; x < left + step && x < picture->width; x++) {
            sum += x < 0 || y < 0 ? 0 : picture->alpha[y * picture->width + x];
            count++;
        }
    }
    return count ? sum / count : 0;
}

void draw_scaled(const struct picture *picture, double x, double y, double columns, uint32_t color)
{
    double step = picture->width / columns;
    for (int row = floor(y); (row - y) * step < picture->height; row++) {
        for (int column = floor(x); column < x + columns; column++) {
            blend(column, row, color, average(picture, (column - x) * step, (row - y) * step, step));
        }
    }
}

unsigned next_letter(const char **words)
{
    const unsigned char *from = (const unsigned char *)*words;
    int more = *from < 0x80 ? 0 : *from >= 0xf0 ? 3 : *from >= 0xe0 ? 2 : *from >= 0xc0 ? 1 : -1;
    *words += 1;
    if (more < 0) {
        return 0xfffd;
    }
    unsigned code = more == 0 ? *from : *from & (0x3f >> more);
    for (int i = 1; i <= more; i++) {
        if ((from[i] & 0xc0) != 0x80) {
            return 0xfffd;
        }
        code = code << 6 | (from[i] & 0x3f);
    }
    *words += more;
    return code;
}

static const struct letter *letter_of(const struct face *face, unsigned code)
{
    int low = 0, high = face->count - 1;
    while (low <= high) {
        int middle = (low + high) / 2;
        if (face->letters[middle].code == code) {
            return &face->letters[middle];
        }
        if (face->letters[middle].code < code) {
            low = middle + 1;
        } else {
            high = middle - 1;
        }
    }
    return letter_of(face, '?');
}

int text_width(const char *words, const struct face *face)
{
    int sum = 0;
    while (*words) {
        sum += letter_of(face, next_letter(&words))->advance;
    }
    return sum;
}

int draw_text(const char *words, const struct face *face, int x, int y, uint32_t color)
{
    while (*words) {
        const struct letter *letter = letter_of(face, next_letter(&words));
        for (int row = 0; row < face->height && y + row < clip_bottom; row++) {
            for (int column = 0; column < letter->advance + 4; column++) {
                blend(x - 2 + column, y + row, color, face->pixels[row * face->width + letter->x + column]);
            }
        }
        x += letter->advance;
    }
    return x;
}

int draw_text_within(const char *words, const struct face *face, int x, int y, int columns, uint32_t color)
{
    if (text_width(words, face) <= columns) {
        return draw_text(words, face, x, y, color);
    }
    const char *dots = "\u2026", *end = words;
    int left = columns - text_width(dots, face);
    while (*end) {
        const char *next = end;
        left -= letter_of(face, next_letter(&next))->advance;
        if (left < 0) {
            break;
        }
        end = next;
    }
    char *start = strndup(words, end - words);
    x = draw_text(dots, face, draw_text(start, face, x, y, color), y, color);
    free(start);
    return x;
}

void draw_centered(const char *words, const struct face *face, int y, uint32_t color)
{
    draw_text(words, face, (width - text_width(words, face)) / 2, y, color);
}

void draw_loading(const struct loading *loading, bool with_logo)
{
    int middle = height / 2, full = 360 * scale, thick = 6 * scale, left = (width - full) / 2;
    double length = full * loading->percent / 100;
    fill(0, 0, width, height, PAGE);
    if (with_logo) {
        draw_picture(loading->logo, (width - loading->logo->width) / 2, LOADING_LOGO_TOP, INK);
    }
    fill_round(left, middle + 20 * scale, full, thick, thick / 2.0, TRACK);
    fill_round(left, middle + 20 * scale, fmax(length, thick), thick, thick / 2.0, INK);
    draw_centered(loading->status, loading->large, middle + 48 * scale, INK);
    draw_centered(loading->detail, loading->small, middle + 76 * scale, FAINT);
    draw_centered("Nothing on this PC is changed. Keep the dongle plugged in.", loading->small, height - 60 * scale, FAINT);
    draw_centered("Esc shows the details", loading->small, height - 36 * scale, FAINT);
}
