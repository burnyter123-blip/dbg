#include "pointing.h"

#include <stddef.h>

static const char *send_mouse(pointing_t *pointing, const mouse_input_t *input)
{
    const char *error = pointing->send_mouse(input);
    if (error == NULL) {
        pointing->mouse_buttons = input->buttons;
    }
    return error;
}

static const char *send_pointer(pointing_t *pointing, const pointer_input_t *input)
{
    const char *error = pointing->send_pointer(input);
    if (error == NULL) {
        pointing->pointer_buttons = input->buttons;
        pointing->pointer_x = input->x;
        pointing->pointer_y = input->y;
    }
    return error;
}

static const char *release_mouse(pointing_t *pointing)
{
    return pointing->mouse_buttons == 0 ? NULL : send_mouse(pointing, &(mouse_input_t){0});
}

/* Stays where it is, so that a drag ends there. */
static const char *release_pointer(pointing_t *pointing)
{
    if (pointing->pointer_buttons == 0) {
        return NULL;
    }
    return send_pointer(pointing, &(pointer_input_t){.x = pointing->pointer_x, .y = pointing->pointer_y});
}

const char *pointing_move_mouse(pointing_t *pointing, const mouse_input_t *input)
{
    const char *error = release_pointer(pointing);
    return error != NULL ? error : send_mouse(pointing, input);
}

const char *pointing_move_pointer(pointing_t *pointing, const pointer_input_t *input)
{
    const char *error = release_mouse(pointing);
    if (error != NULL) {
        return error;
    }
    /* Linux ignores a position equal to the previous one, even if another mouse
     * has moved the cursor since. Coming from the position next to it makes the
     * cursor go there every time. */
    const pointer_input_t beside = {.x = input->x ^ 1, .y = input->y, .buttons = pointing->pointer_buttons};
    error = send_pointer(pointing, &beside);
    return error != NULL ? error : send_pointer(pointing, input);
}

bool pointing_holds_buttons(const pointing_t *pointing)
{
    return pointing->mouse_buttons != 0 || pointing->pointer_buttons != 0;
}

void pointing_release(pointing_t *pointing)
{
    release_mouse(pointing);
    release_pointer(pointing);
    /* A PC that does not take the release has gone, and the buttons with it. */
    pointing->mouse_buttons = 0;
    pointing->pointer_buttons = 0;
}
