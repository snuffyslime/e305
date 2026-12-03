#include "my_application.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <glib/gstdio.h>
#include <string>
#include <sys/stat.h>

#ifdef HAVE_LIBSECRET
#include <libsecret/secret.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* main_window;
  gulong main_window_destroy_handler_id;
  FlMethodChannel* share_channel;
  FlMethodChannel* secure_storage_channel;
  FlMethodChannel* storage_channel;
  FlMethodChannel* network_status_channel;
  GNetworkMonitor* network_monitor;
  gulong network_changed_handler_id;
  gchar* last_network_type;
  FlMethodChannel* notifications_channel;
  GDBusConnection* session_bus;
  guint notification_action_subscription;
  // Maps Dart notification id (gchar*) -> freedesktop notification id
  // (GUINT_TO_POINTER) so re-posting the same id replaces instead of stacking.
  GHashTable* notification_ids;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

namespace {

constexpr char kShareChannelName[] = "org.snuffyslime.e305/share";
constexpr char kSecureStorageChannelName[] =
    "org.snuffyslime.e305/secure_storage";
constexpr char kStorageChannelName[] = "org.snuffyslime.e305/storage";
constexpr char kNetworkStatusChannelName[] =
    "org.snuffyslime.e305/network_status";
constexpr char kNotificationsChannelName[] =
    "org.snuffyslime.e305/notifications";
constexpr char kFreedesktopNotificationsName[] = "org.freedesktop.Notifications";
constexpr char kFreedesktopNotificationsPath[] =
    "/org/freedesktop/Notifications";
constexpr char kNativeShareCopiedSignal[] = "copied";

constexpr guint kClipboardTargetGnomeCopiedFiles = 1;
constexpr guint kClipboardTargetUriList = 2;
constexpr guint kClipboardTargetImage = 3;
constexpr gint64 kMaxClipboardPixbufBytes = 32LL * 1024LL * 1024LL;

// === Share Channel (GTK Clipboard) ===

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

static bool copy_text_to_gtk_clipboard(const gchar* text) {
  if (text == nullptr || text[0] == '\0') return false;
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) return false;
  gtk_clipboard_set_text(clipboard, text, -1);
  gtk_clipboard_store(clipboard);
  return true;
}

static bool has_suffix_ci(const std::string& str, const char* suffix) {
  const size_t suffix_len = std::strlen(suffix);
  if (str.size() < suffix_len) return false;
  const size_t offset = str.size() - suffix_len;
  for (size_t i = 0; i < suffix_len; ++i) {
    if (std::tolower(static_cast<unsigned char>(str[offset + i])) !=
        std::tolower(static_cast<unsigned char>(suffix[i]))) {
      return false;
    }
  }
  return true;
}

static bool is_blocked_sensitive_path(const std::string& canonical_path) {
  if (canonical_path.rfind("/etc/", 0) == 0 ||
      canonical_path.rfind("/proc/", 0) == 0 ||
      canonical_path.rfind("/sys/", 0) == 0) {
    return true;
  }

  static constexpr const char* kBlockedExtensions[] = {
      ".sqlite",     ".sqlite-wal", ".sqlite-shm", ".sqlite-journal",
      ".db",         ".db-wal",     ".db-shm",     ".db-journal",
      ".xml",        ".plist",      ".pem",        ".key",
      ".p12",        ".pfx",
  };
  const size_t slash = canonical_path.find_last_of('/');
  const std::string leaf =
      (slash == std::string::npos) ? canonical_path : canonical_path.substr(slash + 1);
  for (const char* ext : kBlockedExtensions) {
    if (has_suffix_ci(leaf, ext)) {
      return true;
    }
  }

  static constexpr const char* kBlockedDirSegments[] = {
      "shared_prefs", "databases", ".ssh", ".gnupg", ".aws", ".kube",
  };
  size_t pos = 0;
  const size_t dir_end = (slash == std::string::npos) ? 0 : slash;
  while (pos < dir_end) {
    while (pos < dir_end && canonical_path[pos] == '/') ++pos;
    size_t next = canonical_path.find('/', pos);
    if (next == std::string::npos || next > dir_end) next = dir_end;
    if (next > pos) {
      std::string seg = canonical_path.substr(pos, next - pos);
      std::transform(seg.begin(), seg.end(), seg.begin(), [](unsigned char c) {
        return static_cast<char>(std::tolower(c));
      });
      for (const char* blocked : kBlockedDirSegments) {
        if (seg == blocked) {
          return true;
        }
      }
    }
    pos = next;
  }
  return false;
}

static bool is_safe_share_file_path(const gchar* file_path,
                                    std::string* canonical_out,
                                    gint64* size_out) {
  if (file_path == nullptr || file_path[0] == '\0') return false;

  GStatBuf lst;
  if (g_lstat(file_path, &lst) != 0) return false;
  if (!S_ISREG(lst.st_mode)) return false;

  char* resolved = ::realpath(file_path, nullptr);
  if (resolved == nullptr) return false;
  std::string canonical(resolved);
  std::free(resolved);

  if (canonical.empty() || is_blocked_sensitive_path(canonical)) {
    return false;
  }

  GStatBuf st;
  if (g_stat(canonical.c_str(), &st) != 0 || !S_ISREG(st.st_mode) ||
      st.st_size <= 0) {
    return false;
  }

  if (canonical_out != nullptr) *canonical_out = std::move(canonical);
  if (size_out != nullptr) *size_out = static_cast<gint64>(st.st_size);
  return true;
}

static bool apply_prepared_file_to_gtk_clipboard(const gchar* canonical_path,
                                                 GdkPixbuf* pixbuf) {
  if (canonical_path == nullptr || canonical_path[0] == '\0') return false;

  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) return false;

  g_autofree gchar* file_uri =
      g_filename_to_uri(canonical_path, nullptr, nullptr);
  if (file_uri == nullptr) return false;

  auto* data = g_new0(LinuxFileClipboardData, 1);
  data->gnome_copied_files = g_strdup_printf("copy\n%s", file_uri);
  data->uri_list = g_strdup_printf("%s\r\n", file_uri);
  if (pixbuf != nullptr) {
    data->pixbuf = GDK_PIXBUF(g_object_ref(pixbuf));
  }

  GtkTargetList* target_list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add(
      target_list,
      gdk_atom_intern_static_string("x-special/gnome-copied-files"), 0,
      kClipboardTargetGnomeCopiedFiles);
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

struct ShareFileTaskInput {
  gchar* file_path;
  gchar* mime_type;
};

static void share_file_task_input_free(gpointer ptr) {
  auto* input = static_cast<ShareFileTaskInput*>(ptr);
  if (input == nullptr) return;
  g_free(input->file_path);
  g_free(input->mime_type);
  g_free(input);
}

struct ShareFileTaskOutput {
  gchar* canonical_path;
  GdkPixbuf* pixbuf;
};

static void share_file_task_output_free(gpointer ptr) {
  auto* output = static_cast<ShareFileTaskOutput*>(ptr);
  if (output == nullptr) return;
  g_free(output->canonical_path);
  g_clear_object(&output->pixbuf);
  g_free(output);
}

static void share_file_worker_thread(GTask* task,
                                     gpointer source_object,
                                     gpointer task_data,
                                     GCancellable* cancellable) {
  auto* input = static_cast<ShareFileTaskInput*>(task_data);
  if (input == nullptr || input->file_path == nullptr) {
    g_task_return_pointer(task, nullptr, nullptr);
    return;
  }

  std::string canonical_path;
  gint64 file_size = 0;
  if (!is_safe_share_file_path(input->file_path, &canonical_path, &file_size)) {
    g_task_return_pointer(task, nullptr, nullptr);
    return;
  }

  auto* output = g_new0(ShareFileTaskOutput, 1);
  output->canonical_path = g_strdup(canonical_path.c_str());
  if (is_static_image_mime(input->mime_type) &&
      file_size <= kMaxClipboardPixbufBytes) {
    output->pixbuf = gdk_pixbuf_new_from_file(canonical_path.c_str(), nullptr);
  }
  g_task_return_pointer(task, output, share_file_task_output_free);
}

static void on_share_file_prepared(GObject* source_object,
                                   GAsyncResult* res,
                                   gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  auto* output = static_cast<ShareFileTaskOutput*>(
      g_task_propagate_pointer(G_TASK(res), nullptr));
  bool handled = false;
  if (output != nullptr) {
    handled = apply_prepared_file_to_gtk_clipboard(output->canonical_path,
                                                   output->pixbuf);
    share_file_task_output_free(output);
  }
  g_autoptr(FlValue) result = handled
                                  ? fl_value_new_string(kNativeShareCopiedSignal)
                                  : fl_value_new_bool(FALSE);
  fl_method_call_respond_success(call, result, nullptr);
}

static void handle_share_method_call(FlMethodChannel* channel,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  if (std::strcmp(method, "shareText") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* text = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* text_val = fl_value_lookup_string(args, "text");
      if (text_val != nullptr &&
          fl_value_get_type(text_val) == FL_VALUE_TYPE_STRING) {
        text = fl_value_get_string(text_val);
      }
    }
    // GTK has no share sheet: report "copied" (not a native share) so Dart
    // shows "Copied to clipboard" instead of "Share sheet opened".
    const bool handled = copy_text_to_gtk_clipboard(text);
    g_autoptr(FlValue) result = handled
                                    ? fl_value_new_string(kNativeShareCopiedSignal)
                                    : fl_value_new_bool(FALSE);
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
    if (file_path == nullptr || file_path[0] == '\0') {
      g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
      fl_method_call_respond_success(method_call, result, nullptr);
      return;
    }

    // Validate path & decode clipboard image off the GTK main thread via GTask,
    // then update GtkClipboard on the main loop in on_share_file_prepared.
    auto* input = g_new0(ShareFileTaskInput, 1);
    input->file_path = g_strdup(file_path);
    input->mime_type = g_strdup(mime_type);
    GTask* task = g_task_new(nullptr, nullptr, on_share_file_prepared,
                             g_object_ref(method_call));
    g_task_set_task_data(task, input, share_file_task_input_free);
    g_task_run_in_thread(task, share_file_worker_thread);
    g_object_unref(task);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

// === Secure Storage Channel (libsecret / Freedesktop Secret Service) ===

#ifdef HAVE_LIBSECRET
constexpr char kSecretSchemaName[] = "org.snuffyslime.e305";
constexpr size_t kMaxSecretKeyLength = 256;


static const SecretSchema* get_e305_secret_schema() {
  static SecretSchema* schema = nullptr;
  if (schema == nullptr) {
    schema = secret_schema_new(
        kSecretSchemaName, SECRET_SCHEMA_NONE, "application",
        SECRET_SCHEMA_ATTRIBUTE_STRING, "key", SECRET_SCHEMA_ATTRIBUTE_STRING,
        nullptr);
  }
  return schema;
}

static bool is_valid_secret_key(const gchar* key) {
  if (key == nullptr) return false;
  const size_t len = std::strlen(key);
  if (len == 0 || len > kMaxSecretKeyLength) return false;
  for (size_t i = 0; i < len; ++i) {
    if (!std::isspace(static_cast<unsigned char>(key[i]))) {
      return true;
    }
  }
  return false;
}

static const gchar* extract_secret_key(FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* key_val = fl_value_lookup_string(args, "key");
  if (key_val == nullptr || fl_value_get_type(key_val) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  const gchar* key = fl_value_get_string(key_val);
  return is_valid_secret_key(key) ? key : nullptr;
}

static bool is_secret_service_unavailable(const GError* error) {
  if (error == nullptr) return false;
  if (error->domain == G_DBUS_ERROR) {
    switch (error->code) {
      case G_DBUS_ERROR_SERVICE_UNKNOWN:
      case G_DBUS_ERROR_NAME_HAS_NO_OWNER:
      case G_DBUS_ERROR_SPAWN_EXEC_FAILED:
      case G_DBUS_ERROR_SPAWN_FORK_FAILED:
      case G_DBUS_ERROR_SPAWN_CHILD_EXITED:
      case G_DBUS_ERROR_SPAWN_CHILD_SIGNALED:
      case G_DBUS_ERROR_SPAWN_FAILED:
      case G_DBUS_ERROR_SPAWN_SETUP_FAILED:
      case G_DBUS_ERROR_SPAWN_SERVICE_NOT_FOUND:
      case G_DBUS_ERROR_NO_SERVER:
      case G_DBUS_ERROR_NO_REPLY:
      case G_DBUS_ERROR_DISCONNECTED:
      case G_DBUS_ERROR_IO_ERROR:
      case G_DBUS_ERROR_FAILED:
        return true;
      default:
        return false;
    }
  }
  if (error->domain == G_IO_ERROR) {
    switch (error->code) {
      case G_IO_ERROR_NOT_FOUND:
      case G_IO_ERROR_CONNECTION_REFUSED:
      case G_IO_ERROR_CLOSED:
      case G_IO_ERROR_DBUS_ERROR:
      case G_IO_ERROR_NOT_SUPPORTED:
        return true;
      default:
        return false;
    }
  }
  return false;
}

static void respond_secret_error(FlMethodCall* call, const GError* error,
                                 const gchar* fallback_msg) {
  const gchar* code = is_secret_service_unavailable(error)
                          ? "SECURE_STORAGE_UNAVAILABLE"
                          : "SECURE_STORAGE_ERROR";
  const gchar* message =
      (error != nullptr && error->message != nullptr) ? error->message
                                                      : fallback_msg;
  fl_method_call_respond_error(call, code, message, nullptr, nullptr);
}

static void on_secret_lookup_ready(GObject* source_object, GAsyncResult* res,
                                   gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autoptr(GError) error = nullptr;
  gchar* password = secret_password_lookup_finish(res, &error);
  if (error != nullptr) {
    respond_secret_error(call, error, "Keyring lookup failed.");
    return;
  }
  if (password == nullptr) {
    g_autoptr(FlValue) null_val = fl_value_new_null();
    fl_method_call_respond_success(call, null_val, nullptr);
    return;
  }
  g_autoptr(FlValue) str_val = fl_value_new_string(password);
  secret_password_free(password);
  fl_method_call_respond_success(call, str_val, nullptr);
}

static void on_secret_store_ready(GObject* source_object, GAsyncResult* res,
                                  gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autoptr(GError) error = nullptr;
  const gboolean ok = secret_password_store_finish(res, &error);
  if (!ok || error != nullptr) {
    respond_secret_error(call, error, "Keyring write failed.");
    return;
  }
  g_autoptr(FlValue) null_val = fl_value_new_null();
  fl_method_call_respond_success(call, null_val, nullptr);
}

static void on_secret_clear_ready(GObject* source_object, GAsyncResult* res,
                                  gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autoptr(GError) error = nullptr;
  secret_password_clear_finish(res, &error);
  if (error != nullptr) {
    respond_secret_error(call, error, "Keyring delete failed.");
    return;
  }
  g_autoptr(FlValue) null_val = fl_value_new_null();
  fl_method_call_respond_success(call, null_val, nullptr);
}

#endif  // HAVE_LIBSECRET

static void handle_secure_storage_method_call(FlMethodChannel* channel,
                                              FlMethodCall* method_call,
                                              gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);

#ifndef HAVE_LIBSECRET
  if (std::strcmp(method, "read") == 0 || std::strcmp(method, "write") == 0 ||
      std::strcmp(method, "delete") == 0 ||
      std::strcmp(method, "deleteAll") == 0) {
    fl_method_call_respond_error(
        method_call, "SECURE_STORAGE_UNAVAILABLE",
        "libsecret-1 support was not compiled into this binary.", nullptr,
        nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
#else
  FlValue* args = fl_method_call_get_args(method_call);

  if (std::strcmp(method, "read") == 0) {
    const gchar* key = extract_secret_key(args);
    if (key == nullptr) {
      fl_method_call_respond_error(method_call, "INVALID_ARGS",
                                   "Missing or invalid key.", nullptr, nullptr);
      return;
    }
    secret_password_lookup(get_e305_secret_schema(), nullptr,
                           on_secret_lookup_ready, g_object_ref(method_call),
                           "application", kSecretSchemaName, "key", key,
                           nullptr);
    return;
  }

  if (std::strcmp(method, "write") == 0) {
    const gchar* key = extract_secret_key(args);
    FlValue* value_val =
        (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP)
            ? fl_value_lookup_string(args, "value")
            : nullptr;
    if (key == nullptr || value_val == nullptr ||
        fl_value_get_type(value_val) != FL_VALUE_TYPE_STRING) {
      fl_method_call_respond_error(method_call, "INVALID_ARGS",
                                   "Missing or invalid key or value.", nullptr,
                                   nullptr);
      return;
    }
    const gchar* value = fl_value_get_string(value_val);
    g_autofree gchar* label = g_strdup_printf("e305 (%s)", key);
    secret_password_store(get_e305_secret_schema(), SECRET_COLLECTION_DEFAULT,
                          label, value, nullptr, on_secret_store_ready,
                          g_object_ref(method_call), "application",
                          kSecretSchemaName, "key", key, nullptr);
    return;
  }

  if (std::strcmp(method, "delete") == 0) {
    const gchar* key = extract_secret_key(args);
    if (key == nullptr) {
      fl_method_call_respond_error(method_call, "INVALID_ARGS",
                                   "Missing or invalid key.", nullptr, nullptr);
      return;
    }
    secret_password_clear(get_e305_secret_schema(), nullptr,
                          on_secret_clear_ready, g_object_ref(method_call),
                          "application", kSecretSchemaName, "key", key,
                          nullptr);
    return;
  }

  if (std::strcmp(method, "deleteAll") == 0) {
    secret_password_clear(get_e305_secret_schema(), nullptr,
                          on_secret_clear_ready, g_object_ref(method_call),
                          "application", kSecretSchemaName, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
#endif
}

// === Storage Channel (GTK Native File & Directory Pickers) ===

static std::string mime_type_for_path(const gchar* path) {
  if (path == nullptr) return "application/octet-stream";
  gboolean uncertain = FALSE;
  g_autofree gchar* content_type =
      g_content_type_guess(path, nullptr, 0, &uncertain);
  if (content_type != nullptr) {
    g_autofree gchar* mime = g_content_type_get_mime_type(content_type);
    if (mime != nullptr && mime[0] != '\0') {
      return std::string(mime);
    }
  }
  const gchar* dot = std::strrchr(path, '.');
  if (dot != nullptr && dot[1] != '\0') {
    g_autofree gchar* ext = g_ascii_strdown(dot + 1, -1);
    if (std::strcmp(ext, "png") == 0) return "image/png";
    if (std::strcmp(ext, "jpg") == 0 || std::strcmp(ext, "jpeg") == 0) {
      return "image/jpeg";
    }
    if (std::strcmp(ext, "gif") == 0) return "image/gif";
    if (std::strcmp(ext, "webp") == 0) return "image/webp";
    if (std::strcmp(ext, "mp4") == 0) return "video/mp4";
    if (std::strcmp(ext, "webm") == 0) return "video/webm";
  }
  return "application/octet-stream";
}

static FlValue* build_picked_media_map(const gchar* file_path) {
  if (file_path == nullptr || file_path[0] == '\0') return nullptr;
  GStatBuf st;
  gint64 file_size = 0;
  if (g_stat(file_path, &st) == 0 && st.st_size > 0) {
    file_size = static_cast<gint64>(st.st_size);
  }
  g_autofree gchar* base_name = g_path_get_basename(file_path);
  const std::string mime = mime_type_for_path(file_path);

  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "path", fl_value_new_string(file_path));
  fl_value_set_string_take(
      map, "name",
      fl_value_new_string(base_name != nullptr ? base_name : file_path));
  fl_value_set_string_take(map, "size", fl_value_new_int(file_size));
  fl_value_set_string_take(map, "mimeType", fl_value_new_string(mime.c_str()));
  return map;
}

enum class PickerKind {
  kDirectory,
  kSingleMediaFile,
  kMultipleMediaFiles,
};

struct NativePickerContext {
  FlMethodCall* method_call;
  PickerKind kind;
};

static void on_native_picker_response(GtkNativeDialog* dialog,
                                      gint response_id,
                                      gpointer user_data) {
  auto* ctx = static_cast<NativePickerContext*>(user_data);
  g_autoptr(FlMethodCall) call = ctx->method_call;
  const PickerKind kind = ctx->kind;
  g_free(ctx);

  if (response_id == GTK_RESPONSE_ACCEPT) {
    GtkFileChooser* chooser = GTK_FILE_CHOOSER(dialog);
    if (kind == PickerKind::kDirectory) {
      g_autofree gchar* folder = gtk_file_chooser_get_filename(chooser);
      if (folder != nullptr && folder[0] != '\0') {
        g_autofree gchar* label = g_path_get_basename(folder);
        g_autoptr(FlValue) map = fl_value_new_map();
        fl_value_set_string_take(map, "uri", fl_value_new_string(folder));
        fl_value_set_string_take(
            map, "label",
            fl_value_new_string(label != nullptr && label[0] != '\0' ? label
                                                                     : folder));
        fl_method_call_respond_success(call, map, nullptr);
      } else {
        g_autoptr(FlValue) null_val = fl_value_new_null();
        fl_method_call_respond_success(call, null_val, nullptr);
      }
    } else if (kind == PickerKind::kSingleMediaFile) {
      g_autofree gchar* path = gtk_file_chooser_get_filename(chooser);
      g_autoptr(FlValue) map = build_picked_media_map(path);
      if (map != nullptr) {
        fl_method_call_respond_success(call, map, nullptr);
      } else {
        g_autoptr(FlValue) null_val = fl_value_new_null();
        fl_method_call_respond_success(call, null_val, nullptr);
      }
    } else {
      GSList* files = gtk_file_chooser_get_filenames(chooser);
      g_autoptr(FlValue) list = fl_value_new_list();
      for (GSList* node = files; node != nullptr; node = node->next) {
        auto* path = static_cast<gchar*>(node->data);
        FlValue* item = build_picked_media_map(path);
        if (item != nullptr) {
          fl_value_append_take(list, item);
        }
        g_free(path);
      }
      g_slist_free(files);
      fl_method_call_respond_success(call, list, nullptr);
    }
  } else if (kind == PickerKind::kMultipleMediaFiles) {
    g_autoptr(FlValue) empty_list = fl_value_new_list();
    fl_method_call_respond_success(call, empty_list, nullptr);
  } else {
    g_autoptr(FlValue) null_val = fl_value_new_null();
    fl_method_call_respond_success(call, null_val, nullptr);
  }

  g_object_unref(dialog);
}

static void add_media_file_filters(GtkFileChooser* chooser) {
  GtkFileFilter* media_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(media_filter, "Media Files (Images & Videos)");
  gtk_file_filter_add_mime_type(media_filter, "image/png");
  gtk_file_filter_add_mime_type(media_filter, "image/jpeg");
  gtk_file_filter_add_mime_type(media_filter, "image/gif");
  gtk_file_filter_add_mime_type(media_filter, "image/webp");
  gtk_file_filter_add_mime_type(media_filter, "video/mp4");
  gtk_file_filter_add_mime_type(media_filter, "video/webm");
  gtk_file_filter_add_pattern(media_filter, "*.png");
  gtk_file_filter_add_pattern(media_filter, "*.jpg");
  gtk_file_filter_add_pattern(media_filter, "*.jpeg");
  gtk_file_filter_add_pattern(media_filter, "*.gif");
  gtk_file_filter_add_pattern(media_filter, "*.webp");
  gtk_file_filter_add_pattern(media_filter, "*.mp4");
  gtk_file_filter_add_pattern(media_filter, "*.webm");
  gtk_file_chooser_add_filter(chooser, media_filter);

  GtkFileFilter* all_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(all_filter, "All Files");
  gtk_file_filter_add_pattern(all_filter, "*");
  gtk_file_chooser_add_filter(chooser, all_filter);
}

static void launch_linux_picker(MyApplication* self, FlMethodCall* method_call,
                                PickerKind kind) {
  const GtkFileChooserAction action =
      (kind == PickerKind::kDirectory) ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER
                                       : GTK_FILE_CHOOSER_ACTION_OPEN;
  const gchar* title =
      (kind == PickerKind::kDirectory)
          ? "Select Folder"
          : (kind == PickerKind::kMultipleMediaFiles ? "Select Media Files"
                                                     : "Select Media File");
  const gchar* accept_label =
      (kind == PickerKind::kDirectory) ? "_Select" : "_Open";

  GtkWindow* parent_window =
      (self->main_window != nullptr && GTK_IS_WINDOW(self->main_window))
          ? self->main_window
          : nullptr;
  GtkFileChooserNative* native = gtk_file_chooser_native_new(
      title, parent_window, action, accept_label, "_Cancel");
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(native), TRUE);

  if (kind != PickerKind::kDirectory) {
    gtk_file_chooser_set_select_multiple(
        GTK_FILE_CHOOSER(native),
        kind == PickerKind::kMultipleMediaFiles ? TRUE : FALSE);
    add_media_file_filters(GTK_FILE_CHOOSER(native));
  }

  auto* ctx = g_new0(NativePickerContext, 1);
  ctx->method_call = FL_METHOD_CALL(g_object_ref(method_call));
  ctx->kind = kind;

  g_signal_connect(native, "response", G_CALLBACK(on_native_picker_response),
                   ctx);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(native));
}

static void handle_storage_method_call(FlMethodChannel* channel,
                                       FlMethodCall* method_call,
                                       gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);

  if (std::strcmp(method, "pickDirectory") == 0) {
    launch_linux_picker(self, method_call, PickerKind::kDirectory);
    return;
  }
  if (std::strcmp(method, "pickMediaFile") == 0) {
    launch_linux_picker(self, method_call, PickerKind::kSingleMediaFile);
    return;
  }
  if (std::strcmp(method, "pickMediaFiles") == 0) {
    launch_linux_picker(self, method_call, PickerKind::kMultipleMediaFiles);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

// === Network Status Channel (GIO GNetworkMonitor) ===

static const gchar* current_linux_network_type(GNetworkMonitor* monitor) {
  if (monitor == nullptr) return "wifi";
  if (!g_network_monitor_get_network_available(monitor)) return "none";
  if (g_network_monitor_get_network_metered(monitor)) return "mobile";
  return "wifi";
}

static void on_linux_network_changed(GNetworkMonitor* monitor,
                                     gboolean network_available,
                                     gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  if (self->network_status_channel == nullptr) return;
  const gchar* next_type = current_linux_network_type(monitor);
  if (self->last_network_type != nullptr &&
      std::strcmp(self->last_network_type, next_type) == 0) {
    return;
  }
  g_free(self->last_network_type);
  self->last_network_type = g_strdup(next_type);

  g_autoptr(FlValue) arg = fl_value_new_string(next_type);
  fl_method_channel_invoke_method(self->network_status_channel,
                                  "networkChanged", arg, nullptr, nullptr,
                                  nullptr);
}

static void handle_network_status_method_call(FlMethodChannel* channel,
                                              FlMethodCall* method_call,
                                              gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  if (std::strcmp(method, "getNetworkType") == 0 ||
      std::strcmp(method, "getNetworkStatus") == 0) {
    const gchar* type = current_linux_network_type(self->network_monitor);
    g_autoptr(FlValue) result = fl_value_new_string(type);
    fl_method_call_respond_success(method_call, result, nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
}

// === Notifications Channel (freedesktop org.freedesktop.Notifications) ===

static const gchar* lookup_map_string(FlValue* args, const gchar* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

static gboolean is_own_notification_id(MyApplication* self, guint32 id) {
  if (self->notification_ids == nullptr || id == 0) return FALSE;
  GHashTableIter iter;
  gpointer value = nullptr;
  g_hash_table_iter_init(&iter, self->notification_ids);
  while (g_hash_table_iter_next(&iter, nullptr, &value)) {
    if (GPOINTER_TO_UINT(value) == id) return TRUE;
  }
  return FALSE;
}

static void on_notification_action_invoked(GDBusConnection* connection,
                                           const gchar* sender_name,
                                           const gchar* object_path,
                                           const gchar* interface_name,
                                           const gchar* signal_name,
                                           GVariant* parameters,
                                           gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  if (parameters == nullptr ||
      !g_variant_is_of_type(parameters, G_VARIANT_TYPE("(us)"))) {
    return;
  }
  guint32 id = 0;
  const gchar* action_key = nullptr;
  g_variant_get(parameters, "(u&s)", &id, &action_key);
  if (!is_own_notification_id(self, id)) return;
  if (self->main_window != nullptr && GTK_IS_WINDOW(self->main_window)) {
    gtk_window_present(self->main_window);
  }
}

static GDBusConnection* ensure_session_bus(MyApplication* self) {
  if (self->session_bus != nullptr) return self->session_bus;
  g_autoptr(GError) error = nullptr;
  self->session_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (self->session_bus == nullptr) {
    g_warning("e305: D-Bus session bus unavailable for notifications: %s",
              error != nullptr ? error->message : "unknown error");
    return nullptr;
  }
  self->notification_action_subscription = g_dbus_connection_signal_subscribe(
      self->session_bus, kFreedesktopNotificationsName,
      kFreedesktopNotificationsName, "ActionInvoked",
      kFreedesktopNotificationsPath, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      on_notification_action_invoked, self, nullptr);
  return self->session_bus;
}

struct PendingNotifyContext {
  MyApplication* self;
  FlMethodCall* method_call;
  gchar* dart_id;
};

static void on_notify_reply(GObject* source, GAsyncResult* res,
                            gpointer user_data) {
  auto* ctx = static_cast<PendingNotifyContext*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), res, &error);
  gboolean shown = FALSE;
  if (reply != nullptr) {
    guint32 notification_id = 0;
    g_variant_get(reply, "(u)", &notification_id);
    if (notification_id != 0 && ctx->self->notification_ids != nullptr &&
        ctx->dart_id != nullptr) {
      g_hash_table_replace(ctx->self->notification_ids,
                           g_strdup(ctx->dart_id),
                           GUINT_TO_POINTER(notification_id));
    }
    shown = TRUE;
  } else if (error != nullptr) {
    g_warning("e305: freedesktop Notify failed: %s", error->message);
  }
  g_autoptr(FlValue) result = fl_value_new_bool(shown);
  fl_method_call_respond_success(ctx->method_call, result, nullptr);
  g_object_unref(ctx->method_call);
  g_object_unref(ctx->self);
  g_free(ctx->dart_id);
  g_free(ctx);
}

static void handle_notifications_method_call(FlMethodChannel* channel,
                                             FlMethodCall* method_call,
                                             gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);

  if (std::strcmp(method, "requestPermission") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(ensure_session_bus(self) != nullptr);
    fl_method_call_respond_success(method_call, result, nullptr);
    return;
  }

  if (std::strcmp(method, "show") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* title = lookup_map_string(args, "title");
    const gchar* body = lookup_map_string(args, "body");
    const gchar* dart_id = lookup_map_string(args, "id");
    const gchar* kind = lookup_map_string(args, "kind");
    GDBusConnection* bus = ensure_session_bus(self);
    if (title == nullptr || title[0] == '\0' || bus == nullptr) {
      g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
      fl_method_call_respond_success(method_call, result, nullptr);
      return;
    }

    guint32 replaces_id = 0;
    if (dart_id != nullptr && self->notification_ids != nullptr) {
      replaces_id = GPOINTER_TO_UINT(
          g_hash_table_lookup(self->notification_ids, dart_id));
    }

    GVariantBuilder hints;
    g_variant_builder_init(&hints, G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&hints, "{sv}", "desktop-entry",
                          g_variant_new_string(APPLICATION_ID));
    g_variant_builder_add(&hints, "{sv}", "urgency", g_variant_new_byte(1));
    const bool is_download = kind != nullptr && std::strcmp(kind, "download") == 0;
    g_variant_builder_add(
        &hints, "{sv}", "category",
        g_variant_new_string(is_download ? "transfer.complete" : "im.received"));

    const gchar* actions[] = {"default", "Open e305"};
    g_autofree gchar* escaped_body =
        g_markup_escape_text(body != nullptr ? body : "", -1);

    auto* ctx = g_new0(PendingNotifyContext, 1);
    ctx->self = MY_APPLICATION(g_object_ref(self));
    ctx->method_call = FL_METHOD_CALL(g_object_ref(method_call));
    ctx->dart_id = g_strdup(dart_id);

    g_dbus_connection_call(
        bus, kFreedesktopNotificationsName, kFreedesktopNotificationsPath,
        kFreedesktopNotificationsName, "Notify",
        g_variant_new("(susss@as@a{sv}i)", "e305", replaces_id, APPLICATION_ID,
                      title, escaped_body, g_variant_new_strv(actions, 2),
                      g_variant_builder_end(&hints), -1),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 3000, nullptr,
        on_notify_reply, ctx);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

static void on_main_window_destroy(GtkWidget* widget, gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  if (self->main_window == GTK_WINDOW(widget)) {
    self->main_window = nullptr;
    self->main_window_destroy_handler_id = 0;
  }
  if (self->session_bus != nullptr &&
      self->notification_action_subscription != 0) {
    g_dbus_connection_signal_unsubscribe(
        self->session_bus, self->notification_action_subscription);
    self->notification_action_subscription = 0;
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  if (self->main_window != nullptr && self->main_window_destroy_handler_id != 0) {
    g_signal_handler_disconnect(self->main_window,
                                self->main_window_destroy_handler_id);
    self->main_window_destroy_handler_id = 0;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->main_window = window;
  self->main_window_destroy_handler_id = g_signal_connect(
      window, "destroy", G_CALLBACK(on_main_window_destroy), self);
  gtk_window_set_default_size(window, 1280, 720);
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
  g_clear_object(&self->secure_storage_channel);
  g_clear_object(&self->storage_channel);
  g_clear_object(&self->network_status_channel);
  g_clear_object(&self->notifications_channel);
  if (self->network_monitor != nullptr && self->network_changed_handler_id != 0) {
    g_signal_handler_disconnect(self->network_monitor,
                                self->network_changed_handler_id);
    self->network_changed_handler_id = 0;
  }

  FlEngine* engine = fl_view_get_engine(view);
  if (engine != nullptr) {
    FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();

    self->share_channel = fl_method_channel_new(messenger, kShareChannelName,
                                                FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->share_channel, handle_share_method_call, nullptr, nullptr);

    self->secure_storage_channel = fl_method_channel_new(
        messenger, kSecureStorageChannelName, FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(self->secure_storage_channel,
                                              handle_secure_storage_method_call,
                                              nullptr, nullptr);

    self->storage_channel = fl_method_channel_new(
        messenger, kStorageChannelName, FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->storage_channel, handle_storage_method_call, self, nullptr);

    self->network_monitor = g_network_monitor_get_default();
    g_free(self->last_network_type);
    self->last_network_type =
        g_strdup(current_linux_network_type(self->network_monitor));
    self->network_status_channel = fl_method_channel_new(
        messenger, kNetworkStatusChannelName, FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(self->network_status_channel,
                                              handle_network_status_method_call,
                                              self, nullptr);
    if (self->network_monitor != nullptr) {
      self->network_changed_handler_id = g_signal_connect(
          self->network_monitor, "network-changed",
          G_CALLBACK(on_linux_network_changed), self);
    }

    self->notifications_channel = fl_method_channel_new(
        messenger, kNotificationsChannelName, FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(self->notifications_channel,
                                              handle_notifications_method_call,
                                              self, nullptr);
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
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->network_monitor != nullptr && self->network_changed_handler_id != 0) {
    g_signal_handler_disconnect(self->network_monitor,
                                self->network_changed_handler_id);
    self->network_changed_handler_id = 0;
  }
  self->network_monitor = nullptr;
  if (self->main_window != nullptr &&
      self->main_window_destroy_handler_id != 0) {
    g_signal_handler_disconnect(self->main_window,
                                self->main_window_destroy_handler_id);
    self->main_window_destroy_handler_id = 0;
  }
  self->main_window = nullptr;
  g_clear_pointer(&self->last_network_type, g_free);
  g_clear_object(&self->share_channel);
  g_clear_object(&self->secure_storage_channel);
  g_clear_object(&self->storage_channel);
  g_clear_object(&self->network_status_channel);
  g_clear_object(&self->notifications_channel);
  if (self->session_bus != nullptr && self->notification_action_subscription != 0) {
    g_dbus_connection_signal_unsubscribe(self->session_bus,
                                         self->notification_action_subscription);
    self->notification_action_subscription = 0;
  }
  g_clear_object(&self->session_bus);
  g_clear_pointer(&self->notification_ids, g_hash_table_unref);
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

static void my_application_init(MyApplication* self) {
  self->notification_ids =
      g_hash_table_new_full(g_str_hash, g_str_equal, g_free, nullptr);
}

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
