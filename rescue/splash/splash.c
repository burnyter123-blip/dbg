/*
 * The loading screen of the rescue system. Runs from the first moment of the
 * initramfs until the agent starts, and draws into the frame buffer.
 *
 * It only watches: live-boot copies the system into memory, and the size of the
 * copy is the progress. Esc shows the messages of the kernel and the numbers.
 */
#include <fcntl.h>
#include <linux/kd.h>
#include <linux/vt.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/klog.h>
#include <sys/stat.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "drawing.h"
#include "pictures.h"

/* The boot loader has already filled this much, see STEPS in pictures.py. */
#define LOADED_BEFORE 20.0
#define LOADED 96.0
#define FRAME_MS 50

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
    if (run < 0 || console < 0 || !open_screen()) {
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
    struct loading loading = {
        .logo = &logos[scale - 1],
        .large = scale == 1 ? &large_1 : &large_2,
        .small = scale == 1 ? &small_1 : &small_2,
    };

    double copying_since = 0;
    loading.percent = LOADED_BEFORE;
    off_t first = 0, total = 0;
    bool copied = false, details = false;
    while (!stopped) {
        double goal = loading.percent;
        loading.status = "Loading the rescue system";
        loading.detail = "";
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
                loading.detail = time_left(took * (total - done) / (done - first), words, sizeof(words));
            }
        } else if (copying_since != 0) {
            copied = true;
            goal = 99;
            loading.status = "Starting";
        }
        loading.percent += (goal - loading.percent) * .15;
        draw_loading(&loading, true);
        show();
        /* From now on only the part with the bar and the words changes. */
        clip(height / 2 + 20 * scale, height / 2 + 100 * scale);

        char key;
        if (read(console, &key, 1) == 1 && key == 27) {
            details = true;
            show_details(console, run);
            break;
        }
        usleep(FRAME_MS * 1000);
    }
    if (!stopped && !details) {
        loading.percent = 100;
        loading.status = "Starting";
        loading.detail = "";
        draw_loading(&loading, true);
        show();
        usleep(300 * 1000);
    }
    tcsetattr(console, TCSANOW, &before);
    /* The picture stays for the interface; the text screens set their mode. */
    if (stopped) {
        ioctl(console, KDSETMODE, KD_TEXT);
    }
    return 0;
}
