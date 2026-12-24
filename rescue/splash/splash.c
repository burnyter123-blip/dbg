/*
 * The loading screen of the rescue system. Runs from the first moment of the
 * initramfs until the agent starts, and draws into the frame buffer.
 *
 * It only watches: live-boot copies the system into memory, and the size of the
 * copy is the progress. Esc shows the messages of the kernel and the numbers.
 */
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <linux/vt.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/klog.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

struct face {
    const unsigned char *letters;
    int width, height;
    struct { short x, advance; } places[95];
};
struct picture {
    const unsigned char *alpha;
    int width, height;
};
#include "pictures.h"

#define PAGE 0x111111
#define INK 0xfafafa
#define FAINT 0x8e8e8e
#define TRACK 0x2c2c2c

/* The boot loader has already filled this much, see STEPS in pictures.py. */
#define LOADED_BEFORE 20.0
#define LOADED 96.0
#define FRAME_MS 50

static struct fb_var_screeninfo mode;
static struct fb_fix_screeninfo memory;
static unsigned char *frame_buffer;
static uint32_t *page;
static int width, height, scale;
static volatile sig_atomic_t stopped;

static void stop(int signal)
{
    stopped = 1;
}

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static void blend(int x, int y, uint32_t color, int alpha)
{
    if (x < 0 || y < 0 || x >= width || y >= height || alpha <= 0) {
        return;
    }
    uint32_t *pixel = &page[y * width + x], mixed = 0;
    for (int shift = 0; shift < 24; shift += 8) {
        int below = *pixel >> shift & 255, above = color >> shift & 255;
        mixed |= (uint32_t)(below + (above - below) * alpha / 255) << shift;
    }
    *pixel = mixed;
}

static void clear(int y, int rows)
{
    for (int i = y * width; i < (y + rows) * width && i < width * height; i++) {
        page[i] = PAGE;
    }
}

static void draw_text(const char *words, const struct face *face, int y, uint32_t color)
{
    int x = 0;
    for (const char *letter = words; *letter; letter++) {
        x += face->places[*letter - 32].advance;
    }
    x = (width - x) / 2;
    for (const char *letter = words; *letter; letter++) {
        int from = face->places[*letter - 32].x, advance = face->places[*letter - 32].advance;
        for (int row = 0; row < face->height; row++) {
            for (int column = 0; column < advance + 4; column++) {
                blend(x - 2 + column, y + row, color, face->letters[row * face->width + from + column]);
            }
        }
        x += advance;
    }
}

/* A line with round ends; the edges are as sharp as a quarter of a pixel. */
static void draw_bar(int y, double percent, uint32_t color)
{
    int full = 360 * scale, thick = 6 * scale, left = (width - full) / 2;
    double length = full * percent / 100, radius = thick / 2.0;
    if (length < thick) {
        return;
    }
    for (int row = 0; row < thick; row++) {
        for (int column = 0; column < full; column++) {
            int inside = 0;
            for (int i = 0; i < 16; i++) {
                double px = column + (i % 4 + .5) / 4, py = row + (i / 4 + .5) / 4 - radius;
                double end = px < radius ? radius - px : px > length - radius ? px - (length - radius) : 0;
                inside += end * end + py * py <= radius * radius;
            }
            blend(left + column, y + row, color, inside * 255 / 16);
        }
    }
}

static void show(int y, int rows)
{
    int bytes = mode.bits_per_pixel / 8;
    unsigned char *line = malloc(width * bytes);
    for (int row = y < 0 ? 0 : y; row < y + rows && row < height; row++) {
        for (int x = 0; x < width; x++) {
            uint32_t color = page[row * width + x];
            uint32_t value = (color >> 16 & 255) >> (8 - mode.red.length) << mode.red.offset |
                             (color >> 8 & 255) >> (8 - mode.green.length) << mode.green.offset |
                             (color & 255) >> (8 - mode.blue.length) << mode.blue.offset;
            memcpy(line + x * bytes, &value, bytes);
        }
        memcpy(frame_buffer + row * memory.line_length, line, width * bytes);
    }
    free(line);
}

static bool open_frame_buffer(void)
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
    return frame_buffer != MAP_FAILED && page != NULL && width >= 640;
}

static off_t size_of(int directory, const char *path)
{
    struct stat status;
    return fstatat(directory, path, &status, 0) == 0 ? status.st_size : -1;
}

static const char *time_left(double left, char *words, size_t size)
{
    if (left > 90) {
        snprintf(words, size, "About %d minutes left", (int)(left / 60 + .5));
    } else if (left > 50) {
        return "About a minute left";
    } else if (left > 5) {
        snprintf(words, size, "About %d seconds left", ((int)left / 10 + 1) * 10);
    } else {
        return "Almost done";
    }
    return words;
}

/* Instead of the picture, for those who want to know what happens. */
static void show_details(int console, int run)
{
    static char messages[1 << 17];
    ioctl(console, KDSETMODE, KD_TEXT);
    fcntl(console, F_SETFL, 0);
    int length = klogctl(3 /* read all */, messages, sizeof(messages) - 1), lines = 0;
    char *from = messages + (length > 0 ? length : 0);
    while (from > messages && (from[-1] != '\n' || ++lines <= 30)) {
        from--;
    }
    dprintf(console, "\033c%s\n", from);
    while (!stopped && size_of(run, "rescue-ready") < 0) {
        off_t done = size_of(run, "live/medium_swap/filesystem.squashfs");
        off_t total = size_of(run, "live/medium/live/filesystem.squashfs");
        if (done >= 0 && total > 0) {
            dprintf(console, "\r  Loaded %.1f of %.1f MB ", done / 1e6, total / 1e6);
        }
        usleep(500 * 1000);
    }
}

int main(void)
{
    /* /run moves into the loaded system; this keeps pointing at it. */
    int run = open("/run", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    int console = open("/dev/tty1", O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (run < 0 || console < 0 || !open_frame_buffer()) {
        return 1;
    }
    signal(SIGTERM, stop);
    signal(SIGHUP, SIG_IGN);
    struct termios before, keys;
    tcgetattr(console, &before);
    keys = before;
    keys.c_lflag &= ~(ICANON | ECHO);
    tcsetattr(console, TCSANOW, &keys);
    ioctl(console, VT_ACTIVATE, 1);
    ioctl(console, KDSETMODE, KD_GRAPHICS);

    static const struct picture logos[] = {LOGO_1, LOGO_2};
    const struct picture *logo = &logos[scale - 1];
    const struct face *large = scale == 1 ? &large_1 : &large_2, *small = scale == 1 ? &small_1 : &small_2;
    int middle = height / 2, bar = middle + 20 * scale, words_at = middle + 48 * scale;
    clear(0, height);
    for (int i = 0; i < logo->width * logo->height; i++) {
        blend((width - logo->width) / 2 + i % logo->width, middle - 96 * scale + i / logo->width, INK, logo->alpha[i]);
    }
    draw_text("Nothing on this PC is changed. Keep the dongle plugged in.", small, height - 60 * scale, FAINT);
    draw_text("Esc shows the details", small, height - 36 * scale, FAINT);

    double shown = LOADED_BEFORE, copying_since = 0;
    off_t first = 0, total = 0;
    bool copied = false, everything = true, details = false;
    while (!stopped) {
        double goal = shown;
        const char *status = "Loading the rescue system", *detail = "";
        char words[40];
        off_t done = size_of(run, "live/medium_swap/filesystem.squashfs");
        if (size_of(run, "rescue-ready") >= 0) {
            break;
        }
        if (done > 0 && !copied) {
            if (copying_since == 0) {
                copying_since = seconds();
                first = done;
                total = size_of(run, "live/medium/live/filesystem.squashfs");
            }
            double took = seconds() - copying_since;
            if (total > 0) {
                goal = LOADED_BEFORE + (LOADED - LOADED_BEFORE) * done / total;
            }
            if (took > 3 && done > first && total >= done) {
                detail = time_left(took * (total - done) / (done - first), words, sizeof(words));
            }
        } else if (copying_since != 0) {
            copied = true;
            goal = 99;
            status = "Starting";
        }
        shown += (goal - shown) * .15;

        clear(bar, words_at + 60 * scale - bar);
        draw_bar(bar, 100, TRACK);
        draw_bar(bar, shown, INK);
        draw_text(status, large, words_at, INK);
        draw_text(detail, small, words_at + 28 * scale, FAINT);
        if (everything) {
            show(0, height);
            everything = false;
        } else {
            show(bar, words_at + 60 * scale - bar);
        }

        char key;
        if (read(console, &key, 1) == 1 && key == 27) {
            details = true;
            show_details(console, run);
            break;
        }
        usleep(FRAME_MS * 1000);
    }
    if (!stopped && !details) {
        clear(bar, 6 * scale);
        draw_bar(bar, 100, INK);
        show(bar, 6 * scale);
        usleep(300 * 1000);
    }
    tcsetattr(console, TCSANOW, &before);
    ioctl(console, KDSETMODE, KD_TEXT);
    return 0;
}
