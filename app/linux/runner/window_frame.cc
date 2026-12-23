#include "window_frame.h"

#include <cstring>

typedef struct {
  GtkWindow* window;
  FlMethodChannel* channel;
  // The part of the view that gets the mouse.
  GtkWidget* input;
  // The compositor wants to know which press starts a move.
  GdkEvent* press;
} WindowFrame;

// Same radius as in lib/ui/window_frame.dart.
static const char kStyle[] =
    "window.rdbg { background: transparent; }"
    "window.rdbg decoration { border-radius: 12px; }"
    "window.rdbg.maximized decoration, window.rdbg.fullscreen decoration,"
    "window.rdbg.tiled decoration { border-radius: 0; }";

static void window_frame_free(gpointer data) {
  WindowFrame* frame = static_cast<WindowFrame*>(data);
  g_clear_object(&frame->channel);
  g_clear_pointer(&frame->press, gdk_event_free);
  g_free(frame);
}

static const char* shape_of(WindowFrame* frame, GdkWindowState state) {
  if ((state & GDK_WINDOW_STATE_MAXIMIZED) != 0) return "maximized";
  const int straight = GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_TILED |
                       GDK_WINDOW_STATE_TOP_TILED |
                       GDK_WINDOW_STATE_BOTTOM_TILED |
                       GDK_WINDOW_STATE_LEFT_TILED |
                       GDK_WINDOW_STATE_RIGHT_TILED;
  // Without a compositor the corners would be black.
  if ((state & straight) != 0 ||
      !gdk_screen_is_composited(gtk_window_get_screen(frame->window))) {
    return "tiled";
  }
  return "floating";
}

static GdkWindowState state_of(WindowFrame* frame) {
  return gdk_window_get_state(
      gtk_widget_get_window(GTK_WIDGET(frame->window)));
}

static gboolean on_window_state(GtkWidget* widget,
                                GdkEventWindowState* event,
                                gpointer data) {
  WindowFrame* frame = static_cast<WindowFrame*>(data);
  // The window itself takes the new state over after this.
  g_autoptr(FlValue) shape =
      fl_value_new_string(shape_of(frame, event->new_window_state));
  fl_method_channel_invoke_method(frame->channel, "shape", shape, nullptr,
                                  nullptr, nullptr);
  return FALSE;
}

static gboolean on_input(GtkWidget* widget, GdkEvent* event, gpointer data) {
  WindowFrame* frame = static_cast<WindowFrame*>(data);
  if (event->type == GDK_BUTTON_PRESS) {
    g_clear_pointer(&frame->press, gdk_event_free);
    frame->press = gdk_event_copy(event);
  }
  return FALSE;
}

static void move(WindowFrame* frame) {
  if (frame->press == nullptr) return;
  g_autoptr(GdkEvent) press = frame->press;
  frame->press = nullptr;
  gtk_window_begin_move_drag(frame->window, press->button.button,
                             press->button.x_root, press->button.y_root,
                             press->button.time);
  // From now on the compositor has the mouse. Without its release the app would
  // believe that the button is still down.
  g_autoptr(GdkEvent) release = gdk_event_copy(press);
  release->type = GDK_BUTTON_RELEASE;
  gtk_widget_event(frame->input, release);
}

static void on_call(FlMethodChannel* channel, FlMethodCall* call,
                    gpointer data) {
  WindowFrame* frame = static_cast<WindowFrame*>(data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlValue) result = nullptr;
  if (strcmp(method, "shape") == 0) {
    result = fl_value_new_string(shape_of(frame, state_of(frame)));
  } else if (strcmp(method, "move") == 0) {
    move(frame);
  } else if (strcmp(method, "minimize") == 0) {
    gtk_window_iconify(frame->window);
  } else if (strcmp(method, "toggleMaximized") == 0) {
    if (gtk_window_is_maximized(frame->window)) {
      gtk_window_unmaximize(frame->window);
    } else {
      gtk_window_maximize(frame->window);
    }
  } else if (strcmp(method, "close") == 0) {
    gtk_window_close(frame->window);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

static void find_event_box(GtkWidget* widget, gpointer data) {
  GtkWidget** found = static_cast<GtkWidget**>(data);
  if (*found != nullptr) return;
  if (GTK_IS_EVENT_BOX(widget)) {
    *found = widget;
  } else if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), find_event_box, data);
  }
}

void window_frame_attach(GtkWindow* window, FlView* view) {
  GtkWidget* widget = GTK_WIDGET(window);
  WindowFrame* frame = g_new0(WindowFrame, 1);
  frame->window = window;
  g_object_set_data_full(G_OBJECT(window), "window-frame", frame,
                         window_frame_free);

  GdkVisual* visual =
      gdk_screen_get_rgba_visual(gtk_widget_get_screen(widget));
  if (visual != nullptr) gtk_widget_set_visual(widget, visual);
  g_autoptr(GtkCssProvider) style = gtk_css_provider_new();
  gtk_css_provider_load_from_data(style, kStyle, -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gtk_widget_get_screen(widget), GTK_STYLE_PROVIDER(style),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  gtk_style_context_add_class(gtk_widget_get_style_context(widget), "rdbg");

  // A title bar of its own keeps the desktop from adding one. It stays hidden.
  gtk_window_set_titlebar(window, gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0));

  find_event_box(GTK_WIDGET(view), &frame->input);
  if (frame->input == nullptr) {
    g_error("The view of this Flutter version has no event box.");
  }
  g_signal_connect(frame->input, "event", G_CALLBACK(on_input), frame);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  frame->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "rdbg/window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(frame->channel, on_call, frame,
                                            nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_window_state),
                   frame);
}
