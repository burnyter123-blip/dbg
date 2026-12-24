#include "interface.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define DEVICES 64

struct pointer pointer = {.x = -1};

static struct device {
    int file;
    /* A touchpad has places too, but they move the pointer by their distance. */
    bool places, touchpad, touched;
    struct input_absinfo x, y;
    double last_x, last_y, moved, since;
} devices[DEVICES];

int parse_key(const char *text, int length, enum key *key)
{
    static const struct { const char *text; enum key key; } known[] = {
        {"\033[A", UP}, {"\033[B", DOWN}, {"\033[C", RIGHT}, {"\033[D", LEFT},
        {"\033[1~", FIRST}, {"\033[4~", LAST}, {"\033[5~", PAGE_UP}, {"\033[6~", PAGE_DOWN},
        {"\033[Z", PREVIOUS}, {"\033\t", PREVIOUS}, {"\r", ENTER}, {"\n", ENTER}, {"\t", NEXT},
        {" ", SPACE}, {"\177", ERASE}, {"\b", ERASE},
    };
    for (size_t i = 0; i < sizeof(known) / sizeof(*known); i++) {
        int size = strlen(known[i].text);
        if (length >= size && !memcmp(text, known[i].text, size)) {
            *key = known[i].key;
            return size;
        }
    }
    *key = NO_KEY;
    if (*text == 27 && length > 1 && text[1] == '[') {
        int end = 2;
        while (end < length && (text[end] < 'A' || end == 2) && text[end] != '~') {
            end++;
        }
        return end < length ? end + 1 : length;
    }
    if (*text == 27) {
        *key = BACK;
        return 1;
    }
    if ((unsigned char)*text < 32) {
        return 1;
    }
    const char *next = text;
    next_letter(&next);
    *key = TEXT;
    return next - text > length ? length : next - text;
}

static bool has_bit(int file, int type, int code)
{
    unsigned char bits[KEY_MAX / 8 + 1] = {0};
    ioctl(file, EVIOCGBIT(type, sizeof(bits)), bits);
    return bits[code / 8] >> (code % 8) & 1;
}

static bool open_device(struct device *device, const char *path)
{
    unsigned char properties[INPUT_PROP_MAX / 8 + 1] = {0};
    int file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (file < 0) {
        return false;
    }
    bool moves = has_bit(file, EV_REL, REL_X) && has_bit(file, EV_KEY, BTN_LEFT);
    bool places = has_bit(file, EV_ABS, ABS_X) && (has_bit(file, EV_KEY, BTN_LEFT) || has_bit(file, EV_KEY, BTN_TOUCH));
    if (!moves && !places) {
        close(file);
        return false;
    }
    *device = (struct device){.file = file, .places = places};
    ioctl(file, EVIOCGPROP(sizeof(properties)), properties);
    device->touchpad = places && (properties[0] >> INPUT_PROP_POINTER & 1) && has_bit(file, EV_KEY, BTN_TOOL_FINGER);
    ioctl(file, EVIOCGABS(ABS_X), &device->x);
    ioctl(file, EVIOCGABS(ABS_Y), &device->y);
    return true;
}

void find_pointers(void)
{
    for (int i = 0; i < DEVICES; i++) {
        char path[32];
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        if (devices[i].file <= 0) {
            open_device(&devices[i], path);
        }
    }
}

int pointer_devices(int *files, int room)
{
    int count = 0;
    for (int i = 0; i < DEVICES && count < room; i++) {
        if (devices[i].file > 0) {
            files[count++] = devices[i].file;
        }
    }
    return count;
}

static void move_to(double x, double y)
{
    pointer.x = fmin(fmax(x, 0), width - 1);
    pointer.y = fmin(fmax(y, 0), height - 1);
    pointer.visible = true;
}

static void move_by(double x, double y)
{
    if (pointer.x < 0) {
        move_to(width / 2, height / 2);
    }
    double speed = hypot(x, y) > 6 ? 1.8 : 1;
    move_to(pointer.x + x * speed * scale, pointer.y + y * speed * scale);
}

static double part_of(const struct input_absinfo *axis, int value)
{
    return axis->maximum > axis->minimum ? (double)(value - axis->minimum) / (axis->maximum - axis->minimum) : 0;
}

static void press(bool down)
{
    pointer.pressed |= down;
    pointer.released |= !down;
}

static void place(struct device *device, int code, int value)
{
    bool across = code == ABS_X;
    double now = part_of(across ? &device->x : &device->y, value);
    double *last = across ? &device->last_x : &device->last_y;
    if (!device->touchpad) {
        if (pointer.x < 0) {
            move_to(0, 0);
        }
        move_to(across ? now * width : pointer.x, across ? pointer.y : now * height);
    } else if (device->touched && *last >= 0) {
        double by = (now - *last) * (across ? 700 : 450);
        device->moved += fabs(by);
        move_by(across ? by : 0, across ? 0 : by);
    }
    *last = now;
}

/* A short touch without a movement is a click. */
static void touch(struct device *device, bool down)
{
    if (!device->touchpad) {
        press(down);
        return;
    }
    if (!down && device->moved < 8 && seconds() - device->since < .25) {
        press(true);
        press(false);
    }
    device->touched = down;
    device->last_x = device->last_y = -1;
    device->moved = 0;
    device->since = seconds();
}

static void take_event(struct device *device, const struct input_event *event)
{
    if (event->type == EV_REL && event->code == REL_X) {
        move_by(event->value, 0);
    } else if (event->type == EV_REL && event->code == REL_Y) {
        move_by(0, event->value);
    } else if (event->type == EV_REL && event->code == REL_WHEEL) {
        pointer.wheel += event->value;
    } else if (event->type == EV_ABS && (event->code == ABS_X || event->code == ABS_Y)) {
        place(device, event->code, event->value);
    } else if (event->type == EV_KEY && event->code == BTN_LEFT && event->value < 2) {
        press(event->value);
    } else if (event->type == EV_KEY && event->code == BTN_TOUCH && event->value < 2) {
        touch(device, event->value);
    }
}

bool read_pointer(int file)
{
    struct device *device = devices;
    while (device->file != file) {
        device++;
    }
    struct input_event events[64];
    ssize_t length;
    bool any = false;
    while ((length = read(file, events, sizeof(events))) > 0) {
        for (size_t i = 0; i < length / sizeof(*events); i++) {
            take_event(device, &events[i]);
        }
        any = true;
    }
    if (length < 0 && errno == ENODEV) {
        close(file);
        device->file = 0;
    }
    return any;
}

#define ARROW 18
static uint32_t below[ARROW * 2 * ARROW * 2];
static int below_x = -1, below_y;

/* Copies the page below the arrow, or puts it back. */
static void copy_below(bool back)
{
    int size = ARROW * scale;
    for (int i = 0; i < size * size; i++) {
        int x = below_x + i % size, y = below_y + i / size;
        if (x < width && y < height) {
            uint32_t *from = back ? &below[i] : &page[y * width + x], *to = back ? &page[y * width + x] : &below[i];
            *to = *from;
        }
    }
}

void remove_pointer(void)
{
    if (below_x >= 0) {
        copy_below(true);
        below_x = -1;
    }
}

/* An arrow, 12 by 18, drawn from its two edges. */
void draw_pointer(void)
{
    below_x = -1;
    if (!pointer.visible) {
        return;
    }
    below_x = pointer.x;
    below_y = pointer.y;
    copy_below(false);
    int size = ARROW * scale;
    for (int row = 0; row < size; row++) {
        double reach = row < size * .72 ? row * .72 : (size - row) * 1.15;
        for (int column = 0; column <= reach; column++) {
            bool edge = column < scale || column > reach - scale * 1.4 || row >= size - scale;
            blend(below_x + column, below_y + row, edge ? PAGE : INK, 255);
        }
    }
}
