#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

void window_frame_attach(GtkWindow* window, FlView* view);

#endif
