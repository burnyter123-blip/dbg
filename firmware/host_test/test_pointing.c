#include "check.h"
#include "pointing.h"

static char reports[512];
static int reports_until_failure;

static const char *record(const char *text)
{
    if (reports_until_failure == 0) {
        return "the PC does not take input";
    }
    reports_until_failure--;
    strncat(reports, text, sizeof(reports) - strlen(reports) - 1);
    return NULL;
}

static const char *send_mouse(const mouse_input_t *input)
{
    char text[64];
    snprintf(text, sizeof(text), "mouse %d %d %d %d;", input->dx, input->dy, input->wheel, input->buttons);
    return record(text);
}

static const char *send_pointer(const pointer_input_t *input)
{
    char text[64];
    snprintf(text, sizeof(text), "pointer %u %u %d %d;", input->x, input->y, input->wheel, input->buttons);
    return record(text);
}

static pointing_t start(void)
{
    reports[0] = '\0';
    reports_until_failure = -1;
    return (pointing_t){.send_mouse = send_mouse, .send_pointer = send_pointer};
}

static void expect(const char *expected)
{
    CHECK_TEXT(reports, expected);
    reports[0] = '\0';
}

static void test_mouse(void)
{
    pointing_t pointing = start();
    CHECK(pointing_move_mouse(&pointing, &(mouse_input_t){.dx = -3, .dy = 4, .wheel = 1, .buttons = 1}) == NULL);
    expect("mouse -3 4 1 1;");
    CHECK(pointing_holds_buttons(&pointing));
    pointing_release(&pointing);
    expect("mouse 0 0 0 0;");
    CHECK(!pointing_holds_buttons(&pointing));
    pointing_release(&pointing);
    expect("");
}

static void test_pointer(void)
{
    pointing_t pointing = start();
    CHECK(pointing_move_pointer(&pointing, &(pointer_input_t){.x = 100, .y = 200, .buttons = 1}) == NULL);
    expect("pointer 101 200 0 0;pointer 100 200 0 1;");
    CHECK(pointing_holds_buttons(&pointing));
    CHECK(pointing_move_pointer(&pointing, &(pointer_input_t){.x = 32767, .y = 32767, .wheel = -2, .buttons = 1}) == NULL);
    expect("pointer 32766 32767 0 1;pointer 32767 32767 -2 1;");
    pointing_release(&pointing);
    expect("pointer 32767 32767 0 0;");
    CHECK(!pointing_holds_buttons(&pointing));
    pointing_release(&pointing);
    expect("");
    CHECK(pointing_move_pointer(&pointing, &(pointer_input_t){0}) == NULL);
    expect("pointer 1 0 0 0;pointer 0 0 0 0;");
}

static void test_changing_kind(void)
{
    pointing_t pointing = start();
    pointing_move_pointer(&pointing, &(pointer_input_t){.x = 10, .y = 20, .buttons = 1});
    expect("pointer 11 20 0 0;pointer 10 20 0 1;");
    pointing_move_mouse(&pointing, &(mouse_input_t){.dx = 5, .buttons = 2});
    expect("pointer 10 20 0 0;mouse 5 0 0 2;");
    pointing_move_pointer(&pointing, &(pointer_input_t){.x = 10, .y = 20});
    expect("mouse 0 0 0 0;pointer 11 20 0 0;pointer 10 20 0 0;");
    pointing_move_mouse(&pointing, &(mouse_input_t){.dx = 5});
    expect("mouse 5 0 0 0;");
    CHECK(!pointing_holds_buttons(&pointing));
}

static void test_failure(void)
{
    pointing_t pointing = start();
    pointing_move_pointer(&pointing, &(pointer_input_t){.x = 10, .y = 20, .buttons = 1});
    expect("pointer 11 20 0 0;pointer 10 20 0 1;");
    reports_until_failure = 0;
    CHECK(pointing_move_mouse(&pointing, &(mouse_input_t){.buttons = 2}) != NULL);
    expect("");
    CHECK(pointing_holds_buttons(&pointing));
    reports_until_failure = 1;
    CHECK(pointing_move_pointer(&pointing, &(pointer_input_t){.x = 50, .y = 60}) != NULL);
    expect("pointer 51 60 0 1;");
    reports_until_failure = 1;
    pointing_release(&pointing);
    expect("pointer 51 60 0 0;");
    pointing_move_mouse(&pointing, &(mouse_input_t){.buttons = 1});
    reports_until_failure = 0;
    pointing_release(&pointing);
    CHECK(!pointing_holds_buttons(&pointing));
}

int main(void)
{
    RUN(test_mouse);
    RUN(test_pointer);
    RUN(test_changing_kind);
    RUN(test_failure);
}
