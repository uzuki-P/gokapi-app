#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#include <glib-unix.h>
#include <libayatana-appindicator/app-indicator.h>
#include <malloc.h>
#include <signal.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "flutter/generated_plugin_registrant.h"

enum TrayMode {
  TRAY_MODE_HIDE = 0,
  TRAY_MODE_DESTROY = 1,
  TRAY_MODE_CHILD = 2,
  TRAY_MODE_WINDOW_ONLY = 3,
};

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  char* exe_path;
  TrayMode tray_mode;
  GtkWindow* window;
  AppIndicator* indicator;
  gboolean holding;
  GPid child_pid;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void ensure_window_created(MyApplication* self);
static void toggle_window(MyApplication* self);

static void on_child_exited(GPid pid, gint status, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_spawn_close_pid(pid);
  if (self->child_pid == pid) {
    self->child_pid = 0;
  }
  malloc_trim(0);
}

static void spawn_child_window(MyApplication* self) {
  if (self->child_pid > 0) {
    return;
  }
  const char* argv[] = {self->exe_path, "--window", nullptr};
  GError* error = nullptr;
  if (g_spawn_async(nullptr, const_cast<char**>(argv), nullptr,
                    G_SPAWN_DO_NOT_REAP_CHILD, nullptr, nullptr,
                    &self->child_pid, &error)) {
    g_child_watch_add(self->child_pid, on_child_exited, self);
  } else if (error != nullptr) {
    g_warning("Failed to spawn child window: %s", error->message);
    g_error_free(error);
  }
}

static void close_child_window(MyApplication* self) {
  if (self->child_pid > 0) {
    kill(self->child_pid, SIGTERM);
  }
}

static void close_to_tray(MyApplication* self) {
  if (self->tray_mode == TRAY_MODE_CHILD) {
    close_child_window(self);
    return;
  }
  if (self->window == nullptr) {
    return;
  }
  if (self->tray_mode == TRAY_MODE_DESTROY) {
    gtk_widget_destroy(GTK_WIDGET(self->window));
    self->window = nullptr;
    malloc_trim(0);
  } else {
    gtk_widget_hide(GTK_WIDGET(self->window));
  }
}

static void show_from_tray(MyApplication* self) {
  if (self->tray_mode == TRAY_MODE_CHILD) {
    spawn_child_window(self);
    return;
  }
  ensure_window_created(self);
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_present(self->window);
}

static void toggle_window(MyApplication* self) {
  if (self->tray_mode == TRAY_MODE_CHILD) {
    if (self->child_pid > 0) {
      close_to_tray(self);
    } else {
      show_from_tray(self);
    }
    return;
  }
  if (self->window != nullptr && gtk_widget_get_visible(GTK_WIDGET(self->window))) {
    close_to_tray(self);
  } else {
    show_from_tray(self);
  }
}

static gboolean on_window_delete(GtkWidget* widget, GdkEvent* event, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->tray_mode == TRAY_MODE_WINDOW_ONLY) {
    return FALSE;
  }
  close_to_tray(self);
  return TRUE;
}

static void on_tray_toggle(GtkMenuItem* item, gpointer user_data) {
  toggle_window(MY_APPLICATION(user_data));
}

static void on_tray_quit(GtkMenuItem* item, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->child_pid > 0) {
    kill(self->child_pid, SIGTERM);
  }
  if (self->holding) {
    g_application_release(G_APPLICATION(self));
    self->holding = FALSE;
  }
  g_application_quit(G_APPLICATION(self));
}

static gboolean on_sigusr1(gpointer user_data) {
  toggle_window(MY_APPLICATION(user_data));
  return G_SOURCE_CONTINUE;
}

static void setup_tray(MyApplication* self) {
  if (self->indicator != nullptr || self->tray_mode == TRAY_MODE_WINDOW_ONLY) {
    return;
  }
  if (!self->holding) {
    g_application_hold(G_APPLICATION(self));
    self->holding = TRUE;
  }

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  self->indicator = app_indicator_new(
      "gokapi-flutter-tray", "folder-remote",
      APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
  app_indicator_set_status(self->indicator, APP_INDICATOR_STATUS_ACTIVE);
  app_indicator_set_title(self->indicator, "Gokapi Flutter");

  GtkWidget* menu = gtk_menu_new();
  GtkWidget* toggle_item = gtk_menu_item_new_with_label("Show / Hide Gokapi");
  g_signal_connect(toggle_item, "activate", G_CALLBACK(on_tray_toggle), self);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), toggle_item);

  GtkWidget* quit_item = gtk_menu_item_new_with_label("Quit");
  g_signal_connect(quit_item, "activate", G_CALLBACK(on_tray_quit), self);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit_item);

  gtk_widget_show_all(menu);
  app_indicator_set_menu(self->indicator, GTK_MENU(menu));
G_GNUC_END_IGNORE_DEPRECATIONS

  g_unix_signal_add(SIGUSR1, on_sigusr1, self);
}

static void ensure_window_created(MyApplication* self) {
  if (self->window != nullptr) {
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  self->window = window;

  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Gokapi (Flutter)");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Gokapi (Flutter)");
  }

  gtk_window_set_default_size(window, 1100, 720);
  g_signal_connect(window, "delete-event", G_CALLBACK(on_window_delete), self);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  setup_tray(self);
  if (self->tray_mode == TRAY_MODE_CHILD) {
    spawn_child_window(self);
    return;
  }
  ensure_window_created(self);
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  if (*arguments != nullptr && (*arguments)[0] != nullptr) {
    self->exe_path = g_strdup((*arguments)[0]);
  }
  self->tray_mode = TRAY_MODE_HIDE;
  if (*arguments != nullptr) {
    for (int i = 1; (*arguments)[i] != nullptr; i++) {
      if (strcmp((*arguments)[i], "--tray-mode=destroy") == 0) {
        self->tray_mode = TRAY_MODE_DESTROY;
      } else if (strcmp((*arguments)[i], "--tray-mode=child") == 0) {
        self->tray_mode = TRAY_MODE_CHILD;
      } else if (strcmp((*arguments)[i], "--window") == 0) {
        self->tray_mode = TRAY_MODE_WINDOW_ONLY;
      }
    }
  }
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->child_pid > 0) {
    kill(self->child_pid, SIGTERM);
  }
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->exe_path, g_free);
  g_clear_object(&self->indicator);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->tray_mode = TRAY_MODE_HIDE;
  self->window = nullptr;
  self->indicator = nullptr;
  self->holding = FALSE;
  self->child_pid = 0;
}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE,
                                     nullptr));
}
