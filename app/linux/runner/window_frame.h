#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Removes the title bar of the window, but not its shadow and the edges for
// resizing. The app draws the buttons and calls the window through a channel.
void window_frame_attach(GtkWindow* window, FlView* view);

#endif  // RUNNER_WINDOW_FRAME_H_
