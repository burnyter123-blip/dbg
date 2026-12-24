#include "interface.h"
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <unistd.h>

#define LOG "/run/rdbg.log"
#define LINES 1000

enum link agent_link;
static char *lines[LINES];
static int count, file = -1;
static char partial[4096];
static size_t length;
static const char *action_line;

static bool begins(const char *line, const char *with)
{
    return !strncmp(line, with, strlen(with));
}

/* Lines about the connection itself, as the agent words them. */
static bool is_connection(const char *line)
{
    if (begins(line, "Connected to ")) {
        agent_link = LINK_CONNECTED;
    } else if (begins(line, "Found the device")) {
        agent_link = LINK_WAITS;
    } else if (begins(line, "rdbg ") || begins(line, "Waiting for the USB device") || begins(line, "Disconnected: ") ||
               begins(line, "The agent has ended") || strstr(line, " was unplugged")) {
        agent_link = LINK_NONE;
    } else {
        return false;
    }
    return true;
}

static void add_line(const char *text)
{
    char **line = &lines[count % LINES];
    if (action_line == *line) {
        action_line = NULL;
    }
    free(*line);
    *line = strdup(text);
    count++;
    if (*text && !is_connection(text)) {
        action_line = *line;
    }
}

bool open_log(int *watch)
{
    file = open(LOG, O_RDONLY | O_CREAT | O_CLOEXEC, 0644);
    *watch = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
    return file >= 0 && inotify_add_watch(*watch, LOG, IN_MODIFY) >= 0;
}

bool read_log(void)
{
    char data[4096];
    ssize_t got;
    bool changed = false;
    while ((got = read(file, data, sizeof(data))) > 0) {
        changed = true;
        for (ssize_t i = 0; i < got; i++) {
            if (data[i] == '\n' || length == sizeof(partial) - 1) {
                partial[length] = 0;
                add_line(partial);
                length = 0;
            }
            if (data[i] != '\n' && (unsigned char)data[i] >= 32) {
                partial[length++] = data[i];
            }
        }
    }
    return changed;
}

const char *last_action(void)
{
    return action_line;
}

int log_lines(void)
{
    return count < LINES ? count : LINES;
}

const char *log_line(int number)
{
    return lines[count < LINES ? number : (count + number) % LINES];
}
