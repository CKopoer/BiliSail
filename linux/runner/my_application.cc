#include "my_application.h"
#include "linux_media.h"
#include <gdk/gdkwayland.h>

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "window_geometry.h"
#include "x11_interface_scale.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void app_icon_error(FlMethodCall* call, const gchar* message) {
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
      fl_method_error_response_new("invalid_icon", message, nullptr));
  fl_method_call_respond(call, response, nullptr);
}

static void app_icon_method_call(FlMethodChannel* channel, FlMethodCall* call,
                                 gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(call), "setIcon") != 0) {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
        fl_method_not_implemented_response_new());
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  FlValue* args = fl_method_call_get_args(call);
  FlValue* bytes = fl_value_get_type(args) == FL_VALUE_TYPE_MAP
      ? fl_value_lookup_string(args, "image") : nullptr;
  if (!bytes || fl_value_get_type(bytes) != FL_VALUE_TYPE_UINT8_LIST) {
    app_icon_error(call, "Invalid application icon.");
    return;
  }
  g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
  g_autoptr(GError) error = nullptr;
  const bool written = gdk_pixbuf_loader_write(loader, fl_value_get_uint8_list(bytes),
                                               fl_value_get_length(bytes), &error);
  const bool closed = gdk_pixbuf_loader_close(loader, nullptr);
  if (!written || !closed) {
    app_icon_error(call, "Cannot decode the application icon.");
    return;
  }
  GdkPixbuf* icon = gdk_pixbuf_loader_get_pixbuf(loader);
  if (!icon) {
    app_icon_error(call, "Empty application icon.");
    return;
  }
  gtk_window_set_icon(GTK_WINDOW(user_data), icon);
  gtk_window_set_default_icon(icon);
  fl_method_call_respond_success(call, nullptr, nullptr);
}

static void live_network_method_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  if (g_strcmp0(fl_method_call_get_name(call), "preferOriginal") == 0) {
    g_autoptr(FlValue) value = fl_value_new_bool(
        !g_network_monitor_get_network_metered(g_network_monitor_get_default()));
    fl_method_call_respond_success(call, value, nullptr);
  } else {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(call, response, nullptr);
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void desktop_window_method_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* window = GTK_WINDOW(data);
  const auto* name = fl_method_call_get_name(call);
  if (g_strcmp0(name, "getInterfaceScale") == 0) {
    g_autoptr(FlValue) scale = fl_value_new_float(X11InterfaceScale(GTK_WIDGET(window)));
    fl_method_call_respond_success(call, scale, nullptr);
    return;
  }
  auto* args = fl_method_call_get_args(call);
  auto* enabled = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
      ? fl_value_lookup_string(args, "enabled") : nullptr;
  if (g_strcmp0(name, "setMiniPlayer") != 0) {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  if (!enabled || fl_value_get_type(enabled) != FL_VALUE_TYPE_BOOL) {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
        fl_method_error_response_new("invalid_argument", "Expected presentation state.", nullptr));
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  auto* geometry = static_cast<WindowGeometry*>(g_object_get_data(G_OBJECT(window), "bilisail-window-geometry"));
  geometry->SetMiniPlayer(fl_value_get_bool(enabled));
  fl_method_call_respond_success(call, nullptr, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // A GTK header bar lets window_manager hide just the titlebar on both
  // X11 and Wayland while GTK continues to handle the resizable frame.
  // Keep the bar visible until Dart is ready to render the workspace caption.
  GtkWidget* header_bar = gtk_header_bar_new();
  gtk_header_bar_set_show_close_button(GTK_HEADER_BAR(header_bar), TRUE);
  gtk_window_set_titlebar(window, header_bar);
  gtk_window_set_title(window, "BiliSail");
  gtk_widget_show(header_bar);

  gtk_window_set_default_size(window, 1280, 720);
  const bool wayland = GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)));
  if (wayland) {
    auto* visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(GTK_WIDGET(window)));
    if (visual) gtk_widget_set_visual(GTK_WIDGET(window), visual);
    gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
    g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
    gtk_css_provider_load_from_data(css, "window.background { background: transparent; }",
                                    -1, nullptr);
    gtk_style_context_add_provider(gtk_widget_get_style_context(GTK_WIDGET(window)),
                                   GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  }
  // The destroy signal releases this adapter with its native window.
  new WindowGeometry(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_enable_impeller(project, FALSE);
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, wayland ? "rgba(0,0,0,0)" : "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  register_wayland_hdr(view);
  g_autoptr(FlStandardMethodCodec) icon_codec = fl_standard_method_codec_new();
  FlMethodChannel* icon_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "bilisail/app_icon", FL_METHOD_CODEC(icon_codec));
  fl_method_channel_set_method_call_handler(icon_channel, app_icon_method_call,
                                           window, nullptr);
  g_object_set_data_full(G_OBJECT(view), "bilisail-app-icon-channel", icon_channel,
                         g_object_unref);
  auto* desktop_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "bilisail/desktop_window", FL_METHOD_CODEC(icon_codec));
  fl_method_channel_set_method_call_handler(desktop_channel, desktop_window_method_call, window, nullptr);
  g_object_set_data_full(G_OBJECT(view), "bilisail-desktop-window-channel", desktop_channel, g_object_unref);

  auto* live_network = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.bilisail/live_network", FL_METHOD_CODEC(icon_codec));
  fl_method_channel_set_method_call_handler(live_network, live_network_method_call, nullptr, nullptr);
  g_object_set_data_full(G_OBJECT(view), "bilisail-live-network", live_network, g_object_unref);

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
