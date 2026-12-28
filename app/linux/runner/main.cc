#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include "flutter/generated_plugin_registrant.h"
#include "window_frame.h"

static void first_frame(FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void activate(GtkApplication* application) {
  GtkWindow* window = GTK_WINDOW(gtk_application_window_new(application));

  gtk_window_set_title(window, "rdbg");
  g_autofree gchar* program = g_file_read_link("/proc/self/exe", nullptr);
  if (program != nullptr) {
    g_autofree gchar* directory = g_path_get_dirname(program);
    g_autofree gchar* icons = g_build_filename(directory, "icons", nullptr);
    gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(), icons);
  }
  gtk_window_set_icon_name(window, APPLICATION_ID);
  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  window_frame_attach(window, view);

  g_signal_connect(view, "first-frame", G_CALLBACK(first_frame), nullptr);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

int main(int argc, char** argv) {
  g_set_prgname(APPLICATION_ID);
  g_autoptr(GtkApplication) app =
      gtk_application_new(APPLICATION_ID, G_APPLICATION_NON_UNIQUE);
  g_signal_connect(app, "activate", G_CALLBACK(activate), nullptr);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
