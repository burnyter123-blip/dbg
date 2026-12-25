/*
 * The interface of the rescue system. It takes over the first screen from the
 * loading screen, draws into the frame buffer, and runs the tools as programs
 * of their own. It sleeps until something happens.
 *
 * systemd starts it again if it ends or hangs, and after some times shows the
 * messages of the agent as text instead, see interface.service.
 */
#define _GNU_SOURCE
#include "interface.h"
#include <fcntl.h>
#include <linux/kd.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/vt.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define STARTED "/run/interface-started"
#define MOVE_SECONDS .45
/* systemd waits longer than this for a sign of life. */
#define ALIVE_MS 4000
#define UDEV_GROUP 2
#define SOURCES 128

static int console, signals, log_watch, devices, network;
static bool seen = true, stopping;
/* When to look at the disks and the network again, or 0. */
static double disks_at, network_at;

double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

void show_text_screen(int number)
{
    ioctl(console, VT_ACTIVATE, number);
}

static bool open_console(bool *takes_over)
{
    int mode;
    console = open("/dev/tty1", O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (console < 0 || ioctl(console, KDGETMODE, &mode)) {
        return false;
    }
    /* After the loading screen, but not when this program starts once more. */
    *takes_over = mode == KD_GRAPHICS && access(STARTED, F_OK) != 0;
    close(open(STARTED, O_WRONLY | O_CREAT | O_CLOEXEC, 0644));
    struct termios keys;
    tcgetattr(console, &keys);
    cfmakeraw(&keys);
    tcsetattr(console, TCSAFLUSH, &keys);
    struct vt_mode switching = {.mode = VT_PROCESS, .relsig = SIGUSR1, .acqsig = SIGUSR2};
    ioctl(console, KDSETMODE, KD_GRAPHICS);
    ioctl(console, VT_SETMODE, &switching);
    struct vt_stat state;
    seen = ioctl(console, VT_GETSTATE, &state) || state.v_active == 1;
    return true;
}

static void open_signals(void)
{
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGUSR1);
    sigaddset(&set, SIGUSR2);
    sigaddset(&set, SIGTERM);
    sigaddset(&set, SIGCHLD);
    sigprocmask(SIG_BLOCK, &set, NULL);
    signals = signalfd(-1, &set, SFD_CLOEXEC | SFD_NONBLOCK);
}

static int open_netlink(int protocol, unsigned groups)
{
    struct sockaddr_nl address = {.nl_family = AF_NETLINK, .nl_groups = groups};
    int file = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC | SOCK_NONBLOCK, protocol);
    bind(file, (struct sockaddr *)&address, sizeof(address));
    return file;
}

static void tell_systemd(const char *words)
{
    const char *path = getenv("NOTIFY_SOCKET");
    static int file = -1;
    if (path == NULL) {
        return;
    }
    if (file < 0) {
        file = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    }
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    snprintf(address.sun_path, sizeof(address.sun_path), "%s", path);
    if (*path == '@') {
        address.sun_path[0] = 0;
    }
    sendto(file, words, strlen(words), 0, (struct sockaddr *)&address, offsetof(struct sockaddr_un, sun_path) + strlen(path));
}

/* The logo of the loading screen moves to its place while the rest appears. */
static void take_over(void)
{
    struct loading loading = {look.logo, look.large, look.small, 100, "Starting", ""};
    size_t size = width * height * sizeof(*page);
    uint32_t *before = malloc(size), *after = malloc(size);
    draw_loading(&loading, true);
    trust_screen();
    draw_loading(&loading, false);
    memcpy(before, page, size);
    draw_everything(false);
    memcpy(after, page, size);
    double begin = seconds(), part = 0;
    while (part < 1) {
        part = fmin((seconds() - begin) / MOVE_SECONDS, 1);
        double eased = 1 - pow(1 - part, 3);
        double x = (width - look.logo->width) / 2., y = LOADING_LOGO_TOP, columns = look.logo->width;
        memcpy(page, before, size);
        for (int i = 0; i < width * height; i++) {
            if (before[i] != after[i]) {
                blend(i % width, i / width, after[i], 255 * part * part);
            }
        }
        draw_scaled(look.logo, x + (UNIT(22) - x) * eased, y + (UNIT(20) - y) * eased,
                    columns + (look.header->width - columns) * eased, INK);
        show();
        usleep(10 * 1000);
    }
    free(before);
    free(after);
}

static void draw(void)
{
    if (seen) {
        draw_everything(true);
        draw_pointer();
        show();
    }
}

static bool take_signals(void)
{
    struct signalfd_siginfo signal;
    bool changed = false;
    while (read(signals, &signal, sizeof(signal)) == sizeof(signal)) {
        if (signal.ssi_signo == SIGUSR1) {
            seen = false;
            ioctl(console, VT_RELDISP, 1);
        } else if (signal.ssi_signo == SIGUSR2) {
            seen = true;
            ioctl(console, VT_RELDISP, VT_ACKACQ);
            forget_screen();
            changed = true;
        } else if (signal.ssi_signo == SIGTERM) {
            stopping = true;
        } else {
            reap_jobs();
        }
    }
    return changed;
}

static bool take_keys(void)
{
    char text[256];
    ssize_t length = read(console, text, sizeof(text));
    bool changed = false;
    for (int at = 0; at < length;) {
        enum key key;
        int size = parse_key(text + at, length - at, &key);
        if (key != NO_KEY) {
            if (!on_page(PAGE_FILES) || !files_key(key)) {
                press_key(key, text + at, size);
            }
            changed = true;
        }
        at += size;
        if (changed && at < length) {
            /* The next key means what is there after this one. */
            draw_everything(true);
        }
    }
    return changed;
}

static bool take_pointer(void)
{
    bool changed = false;
    if (!seen) {
        pointer.pressed = pointer.released = false;
        pointer.wheel = 0;
        return false;
    }
    if (pointer.wheel) {
        scroll_by(-pointer.wheel * UNIT(60));
        pointer.wheel = 0;
        changed = true;
    }
    changed |= point();
    if (pointer.pressed) {
        changed |= click();
        pointer.pressed = false;
    }
    return changed;
}

static void take_device_events(void)
{
    char event[8192];
    ssize_t length;
    while ((length = read(devices, event, sizeof(event))) > 0) {
        if (memmem(event, length, "SUBSYSTEM=input", 15)) {
            find_pointers();
        } else if (memmem(event, length, "SUBSYSTEM=block", 15) && !memmem(event, length, "/block/loop", 11)
                   && !memmem(event, length, "/block/dm-", 10)) {
            disks_at = seconds() + 1;
        }
    }
}

static void take_network_events(void)
{
    char event[8192];
    while (read(network, event, sizeof(event)) > 0) {
        network_at = seconds() + 1;
    }
}

/* What was put off, to do it once for many events. */
static bool do_what_is_due(void)
{
    bool changed = false;
    if (disks_at && seconds() >= disks_at) {
        disks_at = 0;
        disks_changed();
        changed = true;
    }
    if (network_at && seconds() >= network_at) {
        network_at = 0;
        network_changed();
        changed = true;
    }
    return changed;
}

static int wait_for(struct pollfd *sources)
{
    int files[SOURCES], count = 0, fixed[] = {signals, console, log_watch, devices, network};
    for (size_t i = 0; i < sizeof(fixed) / sizeof(*fixed); i++) {
        sources[count++] = (struct pollfd){.fd = fixed[i], .events = POLLIN};
    }
    int pointers = pointer_devices(files, 64);
    int outputs = job_outputs(files + pointers, SOURCES - 64 - count);
    for (int i = 0; i < pointers + outputs; i++) {
        sources[count++] = (struct pollfd){.fd = files[i], .events = POLLIN};
    }
    int time = seen && displays_move() ? 15 : disks_at || network_at ? 300 : page_moves() ? 1000 : ALIVE_MS;
    poll(sources, count, time);
    return pointers;
}

static void run(void)
{
    struct pollfd sources[SOURCES];
    double told = 0;
    while (!stopping) {
        int pointers = wait_for(sources);
        bool changed = take_signals(), moved = false;
        if (sources[1].revents) {
            changed |= take_keys();
        }
        if (sources[2].revents) {
            char event[4096];
            while (read(log_watch, event, sizeof(event)) > 0) {
            }
            changed |= read_log();
        }
        take_device_events();
        take_network_events();
        for (int i = 0; i < pointers; i++) {
            moved |= sources[5 + i].revents && read_pointer(sources[5 + i].fd);
        }
        if (moved) {
            changed |= take_pointer();
        }
        if (read_jobs()) {
            tell_start_error();
            files_ended();
            clone_ended();
            repair_ended();
            passwd_ended();
            changed = true;
        }
        follow_jobs();
        changed |= do_what_is_due();
        if (changed || page_moves() || displays_move()) {
            draw();
        } else if (moved && seen) {
            remove_pointer();
            draw_pointer();
            show();
        }
        if (seconds() - told > 2) {
            told = seconds();
            tell_systemd("WATCHDOG=1");
        }
    }
}

int main(void)
{
    bool takes_over;
    open_signals();
    if (!read_modules() || !open_screen() || !open_console(&takes_over)) {
        /* There is no picture or no list of modules here, so the text has to do; see the service. */
        return 3;
    }
    choose_look();
    open_log(&log_watch);
    read_log();
    devices = open_netlink(NETLINK_KOBJECT_UEVENT, UDEV_GROUP);
    network = open_netlink(NETLINK_ROUTE, RTMGRP_LINK | RTMGRP_IPV4_IFADDR | RTMGRP_IPV4_ROUTE);
    find_pointers();
    follow_jobs();
    if (takes_over && seen) {
        take_over();
    }
    draw();
    run();
    return 0;
}
