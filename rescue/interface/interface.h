/* The interface of the rescue system: one program on the first screen. */
#ifndef INTERFACE_H
#define INTERFACE_H
#include "drawing.h"
#include <stdbool.h>
#include <stddef.h>

/* jobs.c: the tools run as programs of their own and answer in lines. */
#define FIELDS 12
struct record {
    /* Never NULL; what a line does not have is "". */
    const char *field[FIELDS];
    char *text;
};
struct job {
    int process, output;
    bool running, failed;
    double started;
    struct record *records;
    int count, room;
    char *partial;
    size_t length;
    /* If there is one, it gets the lines, and none is kept. */
    void (*take)(const char *line);
};
void start_job(struct job *job, char *const *command);
/* The input is not seen by others, as an argument is. */
void start_job_with(struct job *job, char *const *command, const char *input);
/* Splits a line into its fields and keeps it. */
void add_record(struct job *job, const char *line);
/* Ends the program and everything it has started. */
void stop_job(struct job *job);
void clear_job(struct job *job);
/* The last record of a kind, or NULL. */
const struct record *find_record(const struct job *job, const char *kind);
bool is_kind(const struct record *record, const char *kind);
int job_outputs(int *outputs, int room);
bool read_jobs(void);
void reap_jobs(void);

/* modules.c: the list of "rescue modules", and the jobs of "rescue-job", which
 * the app starts and watches as well. */
struct module {
    const char *name, *kind, *words, *title, *icon, *start, *button, *busy, *idle, *about;
    /* What runs now, and the last one that ended. */
    struct job now, last;
    int run;
    /* It is wanted once more; and what this run says does not count. */
    bool again, dropped;
};
extern struct module *modules;
extern int module_count;
/* False if the list cannot be read. */
bool read_modules(void);
void follow_jobs(void);
/* The first module of a kind; what is not in the list is an empty one. */
struct module *module_of(const char *kind);
struct module *module_named(const char *name);
bool is_check(const struct module *module);
bool starts_by(const struct module *module, const char *start);
void start_module(struct module *module, char *const *arguments);
/* Once more when it ends, if it runs already. */
void restart_module(struct module *module);
void stop_module(struct module *module);
/* What to show: the one that runs, or else the last one. */
struct job *job_of(struct module *module);
/* The reason why the last start was refused, or NULL; tells it once. */
const char *start_error(void);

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
    /* Only digits. */
    const struct face *number;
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
/* Bytes as people read them, 1000 or 1024 to the next unit. */
const char *size_words(double bytes, int thousand, char *words, size_t size);
/* The records of a kind as a list with numbers; of a job, with ticks for what is done. */
int draw_steps(const struct job *job, const char *kind, bool plan, int y);
void draw_box(int x, int y, bool on, bool inherited);
/* The first item is chosen again. */
void to_top(void);
/* The picture for a name of Lucide. */
const struct picture *find_picture(const char *name);

/* displays.c: what the checks tell, line by line; the kinds are those of emit
 * in rescue.sh. */
uint32_t color_of(const char *state);
/* Draws all of it from y on and returns where it ends. */
int draw_displays(const struct job *job, int y);
/* The score with the names of its areas beside it, or its reasons below. */
int draw_score(const struct job *job, bool wait, int y);
int draw_score_page(const struct job *job, int y);
/* Hides again what was asked for on a page. */
void close_displays(void);
/* A number is on its way to its value; the page has to be drawn often. */
bool displays_move(void);

/* pages.c */
enum page { PAGE_START, PAGE_CHECK, PAGE_FILES, PAGE_CLONE, PAGE_REPAIR, PAGE_PASSWORD, PAGE_ACTIVITY };
void disks_changed(void);
void network_changed(void);
void draw_everything(bool with_logo);
void open_page(int page);
/* The page of a check. */
void open_check(int number);
void go_back(void);
/* Tells it if a job was not started. */
void tell_start_error(void);
void ask(const char *question, const char *details, const char *yes, action *act, int argument);
void close_dialog(void);
/* The bar at the top of a page. The button may be NULL. */
void draw_header(const char *title, action *back, const char *button, bool main, action *act, int argument);
/* Something runs that must not be cut off by a restart; NULL if not. */
const char *busy_with(void);
/* True if the page is there without a question on it. */
bool on_page(enum page page);
/* What changes by itself, such as a time, is on the page. */
bool page_moves(void);

/* places.c: folders to look into, and network shares. */
struct folder {
    char top[512], path[4096];
    /* The folder that was left, to choose its line again. */
    char left[256];
    struct job listing;
    const struct record **entries;
    int count;
};
void open_folder(struct folder *folder, const char *top);
void enter_folder(struct folder *folder, const char *name);
/* False if it is the first one. */
bool leave_folder(struct folder *folder);
/* Sorts what has been read. */
void folder_ended(struct folder *folder);
/* A line of a folder; the box is left out if it is NULL. */
enum tick { NO_BOX, NOT_TICKED, TICKED, TICKED_ABOVE };
int draw_file(const struct record *entry, enum tick tick, action *act, int number, int y);
/* Words instead of the lines while there are none; false if there are some. */
bool draw_folder_state(const struct folder *folder, int y);
/* The shares that are open, for every page. */
extern struct job shares;
void list_shares(void);
int draw_shares(action *choose, action *open_new, int y);
void draw_share_form(int y);
void begin_share_form(void);
/* True once, when the share of the form is open. */
bool share_opened(void);
int draw_field(const char *name, char *text, size_t size, bool hidden, int y);

/* files.c, clone.c and repair.c: the tools with several steps. */
void open_files(void);
void draw_files(void);
bool files_back(void);
bool files_key(enum key key);
void files_ended(void);
void files_disks_changed(void);
/* How much is copied, or NULL if nothing is. */
const char *copy_state(void);
void open_clone(void);
void draw_clone(void);
bool clone_back(void);
void clone_ended(void);
void clone_disks_changed(void);
/* How much is cloned, or NULL if nothing is. */
const char *clone_state(void);
void open_repair(void);
void draw_repair(void);
bool repair_back(void);
void repair_ended(void);
bool repair_runs(void);

void open_passwd(void);
void draw_passwd(void);
bool passwd_back(void);
bool passwd_runs(void);
void passwd_ended(void);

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
