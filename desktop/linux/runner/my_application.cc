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

#include <string>
#include <vector>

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
  FlView* view;
  FlMethodChannel* desktop_channel;
  AppIndicator* indicator;
  gboolean holding;
  GPid child_pid;
  char** drag_out_uris;
  char* drag_out_text;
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
    g_clear_object(&self->desktop_channel);
    gtk_widget_destroy(GTK_WIDGET(self->window));
    self->window = nullptr;
    self->view = nullptr;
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
  if (self->window != nullptr &&
      gtk_widget_get_visible(GTK_WIDGET(self->window))) {
    close_to_tray(self);
  } else {
    show_from_tray(self);
  }
}

static gboolean on_window_delete(GtkWidget* widget, GdkEvent* event,
                                 gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->tray_mode == TRAY_MODE_WINDOW_ONLY) {
    return FALSE;
  }
  close_to_tray(self);
  return TRUE;
}

static void on_drag_data_received(GtkWidget* widget, GdkDragContext* context,
                                  gint x, gint y, GtkSelectionData* data,
                                  guint info, guint time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gboolean success = FALSE;
  gchar** uris = gtk_selection_data_get_uris(data);
  if (uris != nullptr && self->desktop_channel != nullptr) {
    g_autoptr(FlValue) list = fl_value_new_list();
    for (int i = 0; uris[i] != nullptr; i++) {
      gchar* filename = g_filename_from_uri(uris[i], nullptr, nullptr);
      if (filename != nullptr) {
        fl_value_append_take(list, fl_value_new_string(filename));
        g_free(filename);
      }
    }
    if (fl_value_get_length(list) > 0) {
      fl_method_channel_invoke_method(self->desktop_channel, "onFilesDropped",
                                      list, nullptr, nullptr, nullptr);
      success = TRUE;
    }
    g_strfreev(uris);
  }
  gtk_drag_finish(context, success, FALSE, time);
}

static void on_drag_data_get(GtkWidget* widget, GdkDragContext* context,
                             GtkSelectionData* data, guint info, guint time,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (info == 1 && self->drag_out_uris != nullptr) {
    gtk_selection_data_set_uris(data, self->drag_out_uris);
  } else if (self->drag_out_text != nullptr) {
    gtk_selection_data_set_text(data, self->drag_out_text, -1);
  }
}

static void desktop_method_call_cb(FlMethodChannel* channel,
                                   FlMethodCall* method_call,
                                   gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  if (strcmp(method, "showWindow") == 0) {
    show_from_tray(self);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  if (strcmp(method, "startDragOut") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    g_clear_pointer(&self->drag_out_uris, g_strfreev);
    g_clear_pointer(&self->drag_out_text, g_free);

    std::vector<gchar*> uri_vec;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* paths_val = fl_value_lookup_string(args, "paths");
      if (paths_val != nullptr &&
          fl_value_get_type(paths_val) == FL_VALUE_TYPE_LIST) {
        size_t len = fl_value_get_length(paths_val);
        for (size_t i = 0; i < len; i++) {
          FlValue* item = fl_value_get_list_value(paths_val, i);
          if (fl_value_get_type(item) == FL_VALUE_TYPE_STRING) {
            const gchar* path = fl_value_get_string(item);
            gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
            if (uri != nullptr) {
              uri_vec.push_back(uri);
            }
          }
        }
      }
      FlValue* text_val = fl_value_lookup_string(args, "text");
      if (text_val != nullptr &&
          fl_value_get_type(text_val) == FL_VALUE_TYPE_STRING) {
        self->drag_out_text = g_strdup(fl_value_get_string(text_val));
      }
    }

    if (!uri_vec.empty()) {
      self->drag_out_uris = g_new0(gchar*, uri_vec.size() + 1);
      for (size_t i = 0; i < uri_vec.size(); i++) {
        self->drag_out_uris[i] = uri_vec[i];
      }
    }

    if (self->view != nullptr &&
        (self->drag_out_uris != nullptr || self->drag_out_text != nullptr)) {
      GtkTargetList* targets = gtk_target_list_new(nullptr, 0);
      if (self->drag_out_uris != nullptr) {
        gtk_target_list_add_uri_targets(targets, 1);
      }
      if (self->drag_out_text != nullptr) {
        gtk_target_list_add_text_targets(targets, 2);
      }
      gtk_drag_begin_with_coordinates(GTK_WIDGET(self->view), targets,
                                      GDK_ACTION_COPY, 1, nullptr, -1, -1);
      gtk_target_list_unref(targets);
    }

    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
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
      "gokapi-desktop-tray", "folder-remote",
      APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
  app_indicator_set_status(self->indicator, APP_INDICATOR_STATUS_ACTIVE);
  app_indicator_set_title(self->indicator, "Files - Gokapi");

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
    gtk_header_bar_set_title(header_bar, "Files - Gokapi");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Files - Gokapi");
  }

  gtk_window_set_default_size(window, 1100, 720);
  g_signal_connect(window, "delete-event", G_CALLBACK(on_window_delete), self);

  static GtkTargetEntry drop_targets[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0},
  };
  gtk_drag_dest_set(GTK_WIDGET(window), GTK_DEST_DEFAULT_ALL, drop_targets, 1,
                    GDK_ACTION_COPY);
  g_signal_connect(window, "drag-data-received",
                   G_CALLBACK(on_drag_data_received), self);

  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project,
                                                self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  self->view = view;
  g_signal_connect(view, "drag-data-get", G_CALLBACK(on_drag_data_get), self);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->desktop_channel = fl_method_channel_new(
      messenger, "gokapi/desktop", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->desktop_channel, desktop_method_call_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  setup_tray(self);
  if (self->tray_mode == TRAY_MODE_CHILD) {
    spawn_child_window(self);
    return;
  }
  ensure_window_created(self);
}

static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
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
  g_clear_pointer(&self->drag_out_uris, g_strfreev);
  g_clear_pointer(&self->drag_out_text, g_free);
  g_clear_object(&self->desktop_channel);
  g_clear_object(&self->indicator);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->tray_mode = TRAY_MODE_HIDE;
  self->window = nullptr;
  self->view = nullptr;
  self->desktop_channel = nullptr;
  self->indicator = nullptr;
  self->holding = FALSE;
  self->child_pid = 0;
  self->drag_out_uris = nullptr;
  self->drag_out_text = nullptr;
}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
