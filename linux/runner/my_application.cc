#include "my_application.h"

#include <cstring>
#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr char kShareChannelName[] = "org.snuffyslime.e305/share";
constexpr guint kClipboardTargetGnomeCopiedFiles = 1;
constexpr guint kClipboardTargetUriList = 2;
constexpr guint kClipboardTargetImage = 3;
constexpr gint64 kMaxClipboardPixbufBytes = 32LL * 1024LL * 1024LL;

struct LinuxFileClipboardData {
  gchar* gnome_copied_files;
  gchar* uri_list;
  GdkPixbuf* pixbuf;
};

static void linux_file_clipboard_get_func(GtkClipboard* clipboard,
                                          GtkSelectionData* selection_data,
                                          guint info,
                                          gpointer user_data) {
  auto* data = static_cast<LinuxFileClipboardData*>(user_data);
  if (data == nullptr) return;

  if (info == kClipboardTargetGnomeCopiedFiles &&
      data->gnome_copied_files != nullptr) {
    gtk_selection_data_set(
        selection_data, gtk_selection_data_get_target(selection_data), 8,
        reinterpret_cast<const guchar*>(data->gnome_copied_files),
        static_cast<gint>(std::strlen(data->gnome_copied_files)));
  } else if (info == kClipboardTargetUriList && data->uri_list != nullptr) {
    gtk_selection_data_set(
        selection_data, gtk_selection_data_get_target(selection_data), 8,
        reinterpret_cast<const guchar*>(data->uri_list),
        static_cast<gint>(std::strlen(data->uri_list)));
  } else if (info == kClipboardTargetImage && data->pixbuf != nullptr) {
    gtk_selection_data_set_pixbuf(selection_data, data->pixbuf);
  }
}

static void linux_file_clipboard_clear_func(GtkClipboard* clipboard,
                                            gpointer user_data) {
  auto* data = static_cast<LinuxFileClipboardData*>(user_data);
  if (data == nullptr) return;
  g_free(data->gnome_copied_files);
  g_free(data->uri_list);
  g_clear_object(&data->pixbuf);
  g_free(data);
}

static bool is_static_image_mime(const gchar* mime_type) {
  if (mime_type == nullptr) return false;
  return std::strcmp(mime_type, "image/png") == 0 ||
         std::strcmp(mime_type, "image/jpeg") == 0 ||
         std::strcmp(mime_type, "image/webp") == 0;
}

static bool copy_file_to_gtk_clipboard(const gchar* file_path,
                                       const gchar* mime_type) {
  if (file_path == nullptr || file_path[0] == '\0') return false;
  if (!g_file_test(file_path, G_FILE_TEST_IS_REGULAR)) return false;

  GStatBuf st;
  if (g_stat(file_path, &st) != 0 || st.st_size <= 0) return false;

  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) return false;

  g_autofree gchar* file_uri = g_filename_to_uri(file_path, nullptr, nullptr);
  if (file_uri == nullptr) return false;

  auto* data = g_new0(LinuxFileClipboardData, 1);
  data->gnome_copied_files = g_strdup_printf("copy\n%s", file_uri);
  data->uri_list = g_strdup_printf("%s\r\n", file_uri);
  if (is_static_image_mime(mime_type) &&
      st.st_size <= kMaxClipboardPixbufBytes) {
    data->pixbuf = gdk_pixbuf_new_from_file(file_path, nullptr);
  }

  GtkTargetList* target_list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add(target_list,
                      gdk_atom_intern_static_string("x-special/gnome-copied-files"),
                      0, kClipboardTargetGnomeCopiedFiles);
  gtk_target_list_add(target_list,
                      gdk_atom_intern_static_string("text/uri-list"), 0,
                      kClipboardTargetUriList);
  if (data->pixbuf != nullptr) {
    gtk_target_list_add_image_targets(target_list, kClipboardTargetImage, TRUE);
  }

  gint n_targets = 0;
  GtkTargetEntry* targets =
      gtk_target_table_new_from_list(target_list, &n_targets);
  gtk_target_list_unref(target_list);

  const gboolean ok = gtk_clipboard_set_with_data(
      clipboard, targets, n_targets, linux_file_clipboard_get_func,
      linux_file_clipboard_clear_func, data);
  gtk_target_table_free(targets, n_targets);

  if (!ok) {
    linux_file_clipboard_clear_func(clipboard, data);
    return false;
  }
  return true;
}

static void handle_share_method_call(FlMethodChannel* channel,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  if (std::strcmp(method, "shareText") == 0) {
    // Let Dart fall back cleanly to Clipboard.setData for plain links.
    g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(method_call, result, nullptr);
    return;
  }

  if (std::strcmp(method, "shareFile") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* file_path = nullptr;
    const gchar* mime_type = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* path_val = fl_value_lookup_string(args, "filePath");
      if (path_val == nullptr) {
        path_val = fl_value_lookup_string(args, "path");
      }
      if (path_val != nullptr &&
          fl_value_get_type(path_val) == FL_VALUE_TYPE_STRING) {
        file_path = fl_value_get_string(path_val);
      }
      FlValue* mime_val = fl_value_lookup_string(args, "mimeType");
      if (mime_val != nullptr &&
          fl_value_get_type(mime_val) == FL_VALUE_TYPE_STRING) {
        mime_type = fl_value_get_string(mime_val);
      }
    }
    const bool handled = copy_file_to_gtk_clipboard(file_path, mime_type);
    g_autoptr(FlValue) result = fl_value_new_bool(handled ? TRUE : FALSE);
    fl_method_call_respond_success(method_call, result, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* share_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "e305");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window immediately instead of waiting on FlView's "first-frame"
  // signal. On Wayland compositors (such as niri, Hyprland, and sway),
  // realizing an unmapped FlView before showing the GtkWindow can deadlock the
  // main thread with the Impeller raster thread before the window ever maps.
  gtk_widget_show(GTK_WIDGET(window));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_clear_object(&self->share_channel);
  FlEngine* engine = fl_view_get_engine(view);
  if (engine != nullptr) {
    FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    self->share_channel = fl_method_channel_new(messenger, kShareChannelName,
                                                FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->share_channel, handle_share_method_call, nullptr, nullptr);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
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
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->share_channel);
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
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
