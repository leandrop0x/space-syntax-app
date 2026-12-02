#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstdio>
#include <cstring>
#include <sys/statvfs.h>
#include <unistd.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  GtkHeaderBar* header_bar;
  FlMethodChannel* device_channel;
  FlMethodChannel* window_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static FlValue* read_device_budget() {
  gint64 phys_bytes = 0;
  gint64 avail_bytes = 0;

  FILE* meminfo = std::fopen("/proc/meminfo", "r");
  if (meminfo != nullptr) {
    char line[256];
    unsigned long long kb = 0;
    while (std::fgets(line, sizeof(line), meminfo) != nullptr) {
      if (std::sscanf(line, "MemTotal: %llu kB", &kb) == 1) {
        phys_bytes = static_cast<gint64>(kb * 1024ULL);
      } else if (std::sscanf(line, "MemAvailable: %llu kB", &kb) == 1) {
        avail_bytes = static_cast<gint64>(kb * 1024ULL);
      }
    }
    std::fclose(meminfo);
  }

  long nprocs = ::sysconf(_SC_NPROCESSORS_ONLN);
  gint64 processors = nprocs > 0 ? static_cast<gint64>(nprocs) : 4;

  bool low_power = false;
  FILE* profile = std::fopen("/sys/firmware/acpi/platform_profile", "r");
  if (profile != nullptr) {
    char buf[64] = {0};
    if (std::fgets(buf, sizeof(buf), profile) != nullptr) {
      if (std::strstr(buf, "low-power") != nullptr) {
        low_power = true;
      }
    }
    std::fclose(profile);
  }

  gint64 disk_free = 0;
  const gchar* data_dir = g_get_user_data_dir();
  struct statvfs vfs {};
  if (data_dir != nullptr && ::statvfs(data_dir, &vfs) == 0) {
    disk_free = static_cast<gint64>(
        static_cast<unsigned long long>(vfs.f_bavail) *
        static_cast<unsigned long long>(vfs.f_frsize));
  } else if (::statvfs(".", &vfs) == 0) {
    disk_free = static_cast<gint64>(
        static_cast<unsigned long long>(vfs.f_bavail) *
        static_cast<unsigned long long>(vfs.f_frsize));
  }

  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "available_bytes", fl_value_new_int(avail_bytes));
  fl_value_set_string_take(map, "physical_bytes", fl_value_new_int(phys_bytes));
  fl_value_set_string_take(map, "processors", fl_value_new_int(processors));
  fl_value_set_string_take(map, "low_power", fl_value_new_bool(low_power));
  fl_value_set_string_take(map, "disk_free_bytes", fl_value_new_int(disk_free));
  return map;
}

static void device_method_cb(FlMethodChannel* channel,
                             FlMethodCall* method_call,
                             gpointer user_data) {
  const gchar* name = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(name, "budget") == 0) {
    g_autoptr(FlValue) budget = read_device_budget();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(budget));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

static void window_method_cb(FlMethodChannel* channel,
                             FlMethodCall* method_call,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* name = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(name, "setTitle") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* raw = (args != nullptr &&
                        fl_value_get_type(args) == FL_VALUE_TYPE_STRING)
                           ? fl_value_get_string(args)
                           : "";
    g_autofree gchar* full =
        (raw != nullptr && raw[0] != '\0')
            ? g_strdup_printf("SpaceSyntaxApp — %s", raw)
            : g_strdup("SpaceSyntaxApp");
    if (self->window != nullptr) {
      gtk_window_set_title(self->window, full);
    }
    if (self->header_bar != nullptr) {
      gtk_header_bar_set_title(self->header_bar, full);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static gboolean should_use_header_bar(GtkWindow* window) {
  // Use GTK header bar on GNOME (e.g. Ubuntu desktop), and traditional /
  // compositor-managed frames on tiling Wayland/X11 compositors such as
  // Hyprland (Omarchy), Sway, i3, or KDE Plasma.
  const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  if (desktop != nullptr && desktop[0] != '\0') {
    if (std::strstr(desktop, "GNOME") != nullptr) {
      return TRUE;
    }
    return FALSE;
  }
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      return FALSE;
    }
  }
#endif
  return TRUE;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  self->header_bar = nullptr;

  if (should_use_header_bar(window)) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "SpaceSyntaxApp");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
    self->header_bar = header_bar;
  }
  gtk_window_set_title(window, "SpaceSyntaxApp");
  gtk_window_set_default_size(window, 1280, 820);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#10141A");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();

  self->device_channel = fl_method_channel_new(
      messenger, "dev.leandrop0x.foreground/device", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->device_channel, device_method_cb, self, nullptr);

  self->window_channel = fl_method_channel_new(
      messenger, "dev.leandrop0x.foreground/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_method_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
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

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->device_channel);
  g_clear_object(&self->window_channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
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

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
