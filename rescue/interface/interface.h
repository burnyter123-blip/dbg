/* The interface of the rescue system: one program on the first screen. */
#ifndef INTERFACE_H
#define INTERFACE_H
#include "drawing.h"
#include <stdbool.h>
#include <stddef.h>

/* jobs.c: the tools run as programs of their own and answer in lines. */
#define FIELDS 6
struct record {
    /* Never NULL; what a line does not have is "". */
    const char *field[FIELDS];
};
struct job {
    int process, output;
    bool running, failed;
    double started;
    struct record *records;
    int count, room;
    char *partial;
    size_t length;
};
void start_job(struct job *job, char *const *command);
/* Ends the program and everything it has started. */
void stop_job(struct job *job);
void clear_job(struct job *job);
/* The last record of a kind, or NULL. */
const struct record *find_record(const struct job *job, const char *kind);
bool is_kind(const struct record *record, const char *kind);
int job_outputs(int *outputs, int room);
bool read_jobs(void);
void reap_jobs(void);

/* input.c: keys from the terminal, which knows the layout of the keyboard, and
 * pointers from the kernel. */
enum key { NO_KEY, UP, DOWN, LEFT, RIGHT, PAGE_UP, PAGE_DOWN, FIRST, LAST, ENTER, SPACE, BACK, ERASE, NEXT, PREVIOUS, TEXT };
/* Takes one key from the start of the text and tells its length. */
int parse_key(const char *text, int length, enum key *key);
struct pointer {
    double x, y;
    bool visible, pressed, released;
    int wheel;
};
extern struct pointer pointer;
void find_pointers(void);
int pointer_devices(int *devices, int room);
/* True if the pointer has moved or a button was used. */
bool read_pointer(int device);
/* Draws it into the page; removing it is only needed if the page stays. */
void draw_pointer(void);
void remove_pointer(void);

/* widgets.c: what can be chosen, and the parts the pages are made of. */
enum zone { ZONE_SIDE, ZONE_HEADER, ZONE_PAGE, ZONE_DIALOG, ZONES };
typedef void action(int argument);
struct view {
    int left, columns, top, bottom, scroll;
    /* Where the drawn page ends, and how long it is in all. */
    int end, length;
};
extern struct view view;
extern enum zone zone;
extern int focus[ZONES];
/* Where the pointer clicked, or -1 if a key chose. */
extern int clicked_at;
#define UNIT(n) ((n) * scale)

struct look {
    const struct face *large, *small, *text, *heading, *mono;
    const struct picture *logo, *header, *house, *folder, *file, *windows, *repair, *activity, *terminal, *restart, *power,
        *right, *left, *tick, *alert, *fine;
};
extern struct look look;
void choose_look(void);

void begin_items(void);
/* Tells about something that can be chosen; true if it is chosen now. */
bool add_item(enum zone in, int x, int y, int columns, int rows, action *act, int argument);
/* The same for a field that takes text. */
bool add_field(enum zone in, int x, int y, int columns, int rows, char *text, size_t room);
/* True if the page has to be drawn again to show the chosen item. */
bool end_items(void);
bool press_key(enum key key, const char *text, int length);
bool point(void);
bool click(void);
void scroll_by(int rows);

int draw_wrapped(const char *words, const struct face *face, int x, int y, int columns, uint32_t color);
int draw_paragraph(const char *words, const struct face *face, int y, uint32_t color);
int draw_heading(const char *words, const char *below, int y);
/* A line that leads somewhere: a name, what is known, and an arrow. */
int draw_row(const char *name, const char *value, uint32_t color, int y, action *act, int argument);
int draw_fact(const char *name, const char *value, uint32_t color, int y);
/* A button of the page; the first kind is what the person most likely wants. */
int draw_button(enum zone in, const char *words, bool main, int x, int y, action *act, int argument);
int button_width(const char *words);
void draw_progress(double part, int y);

/* pages.c */
enum page { PAGE_START, PAGE_CHECK, PAGE_FILES, PAGE_REPAIR, PAGE_ACTIVITY };
void start_checks(void);
void disks_changed(void);
void network_changed(void);
void checks_ended(void);
void draw_everything(bool with_logo);
void open_page(int page);
void go_back(void);
void ask(const char *question, const char *details, const char *yes, action *act, int argument);
void close_dialog(void);
/* The bar at the top of a page. The button may be NULL. */
void draw_header(const char *title, action *back, const char *button, bool main, action *act, int argument);
/* Something runs that must not be cut off by a restart; NULL if not. */
const char *busy_with(void);
/* Keys may mean something of their own there. */
bool on_files_page(void);
/* What changes by itself, such as a time, is on the page. */
bool page_moves(void);

/* files.c and repair.c: the tools with several steps. */
void open_files(void);
void draw_files(void);
bool files_back(void);
bool files_key(enum key key);
void files_ended(void);
void files_disks_changed(void);
/* How much is copied, or NULL if nothing is. */
const char *copy_state(void);
void open_repair(void);
void draw_repair(void);
bool repair_back(void);
bool repair_runs(void);

/* agent.c: what the agent does, from its log. */
enum link { LINK_NONE, LINK_WAITS, LINK_CONNECTED };
extern enum link agent_link;
bool open_log(int *watch);
bool read_log(void);
const char *last_action(void);
const char *log_line(int number);
int log_lines(void);

/* main.c */
double seconds(void);
void show_text_screen(int number);
#endif
