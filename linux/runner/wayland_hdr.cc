#include "color-management-v1.h"
#include "linux_media.h"
#include "presentation-time.h"
#include "viewporter.h"
#include "wayland_dmabuf.h"
#include "wayland_target.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <gdk/gdkwayland.h>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <unistd.h>

namespace {
constexpr uint32_t pq = WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_ST2084_PQ;
constexpr uint32_t hlg = WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_HLG;
constexpr uint32_t bt2020 = WP_COLOR_MANAGER_V1_PRIMARIES_BT2020;
using Info = wp_image_description_info_v1;
using Description = wp_image_description_v1;
using Feedback = struct wp_presentation_feedback;

// GTK owns the window and dispatches events. The VO arms feedback for the
// same EGL swap or DMA-BUF commit that it will submit at mpv's deadline.
struct Plane {
  int64_t id, owner = 0;
  wl_display *display;
  wl_surface *surface = nullptr;
  wl_subsurface *sub = nullptr;
  wp_viewport *viewport = nullptr;
  wp_color_management_surface_v1 *color = nullptr;
  wp_presentation *presentation = nullptr;
  std::map<Feedback *, uint64_t> pending;
  std::unique_ptr<DirectPlane> direct;
  int width, height;
  bool use_hlg, has_drm, sdr = false;
  bool swapping = false, pending_place = false, direct_mode = false;
  uint64_t sequence = 0;
  std::atomic<bool> placed{false}, presented{false}, swapped{false},
      failed{false}, direct_presented{false};
  std::mutex feedback_lock;
  ~Plane() {
    for (auto &f : pending)
      wp_presentation_feedback_destroy(f.first);
    direct.reset();
    if (color)
      wp_color_management_surface_v1_destroy(color);
    if (viewport)
      wp_viewport_destroy(viewport);
    if (sub)
      wl_subsurface_destroy(sub);
    if (surface)
      wl_surface_destroy(surface);
  }
  void BeginSwap() {
    std::lock_guard<std::mutex> lock(feedback_lock);
    swapping = true;
    if (direct)
      direct->RestoreRgb(color);
    Arm(false);
  }
  void EndSwap(bool ok) {
    std::lock_guard<std::mutex> lock(feedback_lock);
    swapping = false;
    if (!ok)
      failed = true;
    else {
      swapped = true;
      if (pending_place && !failed)
        wl_surface_commit(surface);
    }
    pending_place = false;
  }
  void Present() {
    std::lock_guard<std::mutex> lock(feedback_lock);
    if (failed) {
      direct->next.reset();
      return;
    }
    direct->Attach(surface, color);
    Arm(true);
    wl_surface_commit(surface);
    wl_display_flush(display);
    swapped = true;
  }
  void Arm(bool dmabuf) {
    if (direct_mode != dmabuf) {
      ++sequence;
      direct_mode = dmabuf;
      direct_presented = false;
    }
    // A compositor can discard one swap while already presenting its
    // successor. Track each candidate until GTK dispatches its feedback.
    if (!placed || pending.size() >= 8 ||
        (presented && (!dmabuf || direct_presented)) || failed)
      return;
    auto *f = wp_presentation_feedback(presentation, surface);
    static const wp_presentation_feedback_listener listener = {
        [](void *, Feedback *, wl_output *) {},
        [](void *data, Feedback *f, uint32_t, uint32_t, uint32_t, uint32_t,
           uint32_t, uint32_t,
           uint32_t) { static_cast<Plane *>(data)->Finish(f, true); },
        [](void *data, Feedback *f) {
          static_cast<Plane *>(data)->Finish(f, false);
        }};
    pending.emplace(f, sequence);
    wp_presentation_feedback_add_listener(f, &listener, this);
  }
  void Finish(Feedback *f, bool visible) {
    std::lock_guard<std::mutex> lock(feedback_lock);
    bool current = pending.at(f) == sequence;
    pending.erase(f);
    wp_presentation_feedback_destroy(f);
    if (visible && current && placed && !failed) {
      presented = true;
      direct_presented = direct_mode;
    }
  }
};
std::mutex planes_lock;
std::map<int64_t, std::weak_ptr<Plane>> available;
int64_t next_id = 0; // GTK thread

struct Color {
  Description *desc = nullptr;
  bool ready = false;
  ~Color() {
    if (desc)
      wp_image_description_v1_destroy(desc);
  }
};

struct Host {
  GtkWidget *view;
  wl_display *display = nullptr;
  wl_registry *registry = nullptr;
  wl_compositor *compositor = nullptr;
  wl_subcompositor *sub = nullptr;
  wp_viewporter *viewporter = nullptr;
  wp_presentation *presentation = nullptr;
  wp_color_manager_v1 *manager = nullptr;
  wp_color_management_surface_feedback_v1 *feedback = nullptr;
  Description *preferred = nullptr;
  Info *info = nullptr;
  Color colors[2];
  uint32_t preferred_tf = 0, pending_tf = 0, max_lum = 0, reference = 0;
  bool headroom = false, parametric = false, rec2020 = false, transfers[2] = {};
  bool has_drm = false;
  std::shared_ptr<ImportSupport> import = std::make_shared<ImportSupport>();
  std::map<int64_t, std::shared_ptr<Plane>> planes;
  explicit Host(GtkWidget *v) : view(v) {}
  wl_surface *Parent() const {
    GtkWidget *window = gtk_widget_get_toplevel(GTK_WIDGET(view));
    auto *gdk = gtk_widget_get_window(window);
    return gdk && GDK_IS_WAYLAND_WINDOW(gdk)
               ? gdk_wayland_window_get_wl_surface(gdk)
               : nullptr;
  }
  void ClearPreferred() {
    if (info)
      wp_image_description_info_v1_destroy(info);
    if (preferred)
      wp_image_description_v1_destroy(preferred);
    info = nullptr;
    preferred = nullptr;
  }
  ~Host() {
    for (auto &pair : planes)
      Retire(pair.second);
    ClearPreferred();
    if (feedback)
      wp_color_management_surface_feedback_v1_destroy(feedback);
    if (manager)
      wp_color_manager_v1_destroy(manager);
    // Planes can outlive a Flutter view while mpv is releasing EGL. Retire()
    // disables new requests before any host globals are destroyed.
    if (presentation)
      wp_presentation_destroy(presentation);
    if (viewporter)
      wp_viewporter_destroy(viewporter);
    if (sub)
      wl_subcompositor_destroy(sub);
    if (compositor)
      wl_compositor_destroy(compositor);
    if (registry)
      wl_registry_destroy(registry);
  }
  static void Retire(const std::shared_ptr<Plane> &plane) {
    {
      std::lock_guard<std::mutex> lock(planes_lock);
      available.erase(plane->id);
    }
    std::lock_guard<std::mutex> lock(plane->feedback_lock);
    plane->failed = true;
    wl_subsurface_set_position(plane->sub, -20000, -20000);
  }
  void ReadPreferred() {
    ClearPreferred();
    preferred =
        wp_color_management_surface_feedback_v1_get_preferred_parametric(
            feedback);
    static const wp_image_description_v1_listener listener = {
        [](void *d, Description *, uint32_t, const char *) {
          auto *h = static_cast<Host *>(d);
          h->preferred_tf = 0;
          h->headroom = false;
        },
        [](void *d, Description *desc, uint32_t) {
          static_cast<Host *>(d)->ReadInfo(desc);
        }};
    wp_image_description_v1_add_listener(preferred, &listener, this);
  }
  void ReadInfo(Description *desc) {
    pending_tf = max_lum = reference = 0;
    info = wp_image_description_v1_get_information(desc);
    static const auto coords =
        +[](void *, Info *, int32_t, int32_t, int32_t, int32_t, int32_t,
            int32_t, int32_t, int32_t) {};
    static const auto number = +[](void *, Info *, uint32_t) {};
    static const wp_image_description_info_v1_listener listener = {
        [](void *d, Info *i) {
          auto *h = static_cast<Host *>(d);
          h->preferred_tf = h->pending_tf;
          h->headroom = h->reference > 0 && h->max_lum > h->reference;
          wp_image_description_info_v1_destroy(i);
          h->info = nullptr;
        },
        [](void *, Info *, int fd, uint32_t) { close(fd); },
        coords,
        number,
        number,
        [](void *d, Info *, uint32_t tf) {
          static_cast<Host *>(d)->pending_tf = tf;
        },
        [](void *d, Info *, uint32_t, uint32_t max, uint32_t ref) {
          auto *h = static_cast<Host *>(d);
          h->max_lum = max;
          h->reference = ref;
        },
        coords,
        [](void *, Info *, uint32_t, uint32_t) {},
        number,
        number};
    wp_image_description_info_v1_add_listener(info, &listener, this);
  }
  void InitColors() {
    if (parametric)
      import->InitColor(manager);
    if (!parametric || !rec2020 || !Parent())
      return;
    for (int i = 0; i < 2; i++) {
      if (!transfers[i])
        continue;
      auto *p = wp_color_manager_v1_create_parametric_creator(manager);
      wp_image_description_creator_params_v1_set_tf_named(p, i ? hlg : pq);
      wp_image_description_creator_params_v1_set_primaries_named(p, bt2020);
      auto &color = colors[i];
      color.desc = wp_image_description_creator_params_v1_create(p);
      static const wp_image_description_v1_listener listener = {
          [](void *, Description *, uint32_t, const char *) {},
          [](void *d, Description *, uint32_t) {
            static_cast<Color *>(d)->ready = true;
          }};
      wp_image_description_v1_add_listener(color.desc, &listener, &color);
    }
    feedback = wp_color_manager_v1_get_surface_feedback(manager, Parent());
    static const wp_color_management_surface_feedback_v1_listener listener = {
        [](void *d, wp_color_management_surface_feedback_v1 *, uint32_t) {
          static_cast<Host *>(d)->ReadPreferred();
        }};
    wp_color_management_surface_feedback_v1_add_listener(feedback, &listener,
                                                         this);
    ReadPreferred();
  }
  void Global(wl_registry *r, uint32_t name, const char *type,
              uint32_t version) {
    import->Global(r, name, type, version);
    if (!strcmp(type, "wl_drm") || !strcmp(type, "zwp_linux_dmabuf_v1"))
      has_drm = true;
    else if (!strcmp(type, "wl_compositor"))
      compositor = static_cast<wl_compositor *>(wl_registry_bind(
          r, name, &wl_compositor_interface, std::min(version, 4u)));
    else if (!strcmp(type, "wl_subcompositor"))
      sub = static_cast<wl_subcompositor *>(
          wl_registry_bind(r, name, &wl_subcompositor_interface, 1));
    else if (!strcmp(type, "wp_viewporter"))
      viewporter = static_cast<wp_viewporter *>(
          wl_registry_bind(r, name, &wp_viewporter_interface, 1));
    else if (!strcmp(type, "wp_presentation")) {
      presentation = static_cast<wp_presentation *>(
          wl_registry_bind(r, name, &wp_presentation_interface, 1));
      static const wp_presentation_listener l = {
          [](void *, wp_presentation *, uint32_t) {}};
      wp_presentation_add_listener(presentation, &l, this);
    } else if (!strcmp(type, "wp_color_manager_v1")) {
      manager = static_cast<wp_color_manager_v1 *>(
          wl_registry_bind(r, name, &wp_color_manager_v1_interface, 1));
      static const wp_color_manager_v1_listener listener = {
          [](void *, wp_color_manager_v1 *, uint32_t) {},
          [](void *d, wp_color_manager_v1 *, uint32_t f) {
            if (f == WP_COLOR_MANAGER_V1_FEATURE_PARAMETRIC)
              static_cast<Host *>(d)->parametric = true;
          },
          [](void *d, wp_color_manager_v1 *, uint32_t t) {
            auto *h = static_cast<Host *>(d);
            if (t == pq || t == hlg)
              h->transfers[t == hlg] = true;
            if (t == WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_BT1886)
              h->import->transfer = true;
          },
          [](void *d, wp_color_manager_v1 *, uint32_t p) {
            if (p == bt2020)
              static_cast<Host *>(d)->rec2020 = true;
            if (p == WP_COLOR_MANAGER_V1_PRIMARIES_SRGB)
              static_cast<Host *>(d)->import->rec709 = true;
          },
          [](void *d, wp_color_manager_v1 *) {
            static_cast<Host *>(d)->InitColors();
          }};
      wp_color_manager_v1_add_listener(manager, &listener, this);
    }
  }
  const char *Supported(bool prefer_hlg = false, bool sdr = false) const {
    if (!Parent() || !compositor || !sub || !presentation || !viewporter)
      return nullptr;
    if (sdr)
      return "srgb";
    if (preferred_tf != pq && preferred_tf != hlg && !headroom)
      return nullptr;
    if (prefer_hlg && colors[1].ready)
      return "hlg";
    if (colors[0].ready)
      return "pq";
    return colors[1].ready ? "hlg" : nullptr;
  }
  int64_t Create(int w, int h, bool use_hlg, bool sdr, bool direct) {
    auto *parent = Parent();
    if (!Supported(use_hlg, sdr) || (!sdr && !colors[use_hlg].ready) ||
        (direct && (!sdr || !import->Supported())) ||
        w < 2 || h < 2 || w > 16384 || h > 16384)
      return 0;
    auto plane = std::make_shared<Plane>();
    plane->id = ++next_id;
    plane->display = display;
    plane->width = w;
    plane->height = h;
    plane->use_hlg = use_hlg;
    plane->sdr = sdr;
    plane->has_drm = has_drm;
    plane->presentation = presentation;
    plane->surface = wl_compositor_create_surface(compositor);
    plane->sub = wl_subcompositor_get_subsurface(sub, plane->surface, parent);
    wl_subsurface_place_below(plane->sub, parent);
    wl_subsurface_set_desync(plane->sub);
    plane->viewport = wp_viewporter_get_viewport(viewporter, plane->surface);
    wp_viewport_set_destination(plane->viewport, 1, 1);
    auto *empty = wl_compositor_create_region(compositor);
    wl_surface_set_input_region(plane->surface, empty);
    wl_region_destroy(empty);
    if (!sdr || direct)
      plane->color = wp_color_manager_v1_get_surface(manager, plane->surface);
    if (direct)
      plane->direct = std::make_unique<DirectPlane>(import);
    if (!sdr)
      wp_color_management_surface_v1_set_image_description(
          plane->color, colors[use_hlg].desc,
          WP_COLOR_MANAGER_V1_RENDER_INTENT_PERCEPTUAL);
    planes.emplace(plane->id, plane);
    {
      std::lock_guard<std::mutex> lock(planes_lock);
      available.emplace(plane->id, plane);
    }
    return plane->id;
  }
};

int64_t Integer(FlValue *map, const char *key) {
  auto *v = map && fl_value_get_type(map) == FL_VALUE_TYPE_MAP
                ? fl_value_lookup_string(map, key)
                : nullptr;
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_INT ? fl_value_get_int(v)
                                                        : 0;
}
bool Enabled(FlValue *map, const char *key) {
  auto *value = map && fl_value_get_type(map) == FL_VALUE_TYPE_MAP
                    ? fl_value_lookup_string(map, key)
                    : nullptr;
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}
void Method(FlMethodChannel *, FlMethodCall *call, gpointer data) {
  auto *host = static_cast<Host *>(data);
  auto *args = fl_method_call_get_args(call);
  const char *name = fl_method_call_get_name(call);
  g_autoptr(FlValue) result = nullptr;
  if (!strcmp(name, "supported") || !strcmp(name, "create")) {
    auto *requested = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                          ? fl_value_lookup_string(args, "transfer")
                          : nullptr;
    bool prefer_hlg = requested &&
                      fl_value_get_type(requested) == FL_VALUE_TYPE_STRING &&
                      !strcmp(fl_value_get_string(requested), "hlg");
    bool sdr = Enabled(args, "layered") && requested &&
               fl_value_get_type(requested) == FL_VALUE_TYPE_STRING &&
               !strcmp(fl_value_get_string(requested), "srgb");
    const char *transfer = Integer(args, "view") == fl_view_get_id(FL_VIEW(host->view))
                               ? host->Supported(prefer_hlg, sdr)
                               : nullptr;
    if (transfer && !strcmp(name, "supported"))
      result = fl_value_new_string(transfer);
    if (transfer && !strcmp(name, "create")) {
      auto *t = fl_value_lookup_string(args, "transfer");
      if (t && fl_value_get_type(t) == FL_VALUE_TYPE_STRING &&
          !strcmp(fl_value_get_string(t), transfer)) {
        auto id = host->Create(Integer(args, "width"), Integer(args, "height"),
                               !strcmp(transfer, "hlg"), sdr,
                               Enabled(args, "direct"));
        if (id)
          result = fl_value_new_int(id);
      }
    }
  } else {
    auto id = args && fl_value_get_type(args) == FL_VALUE_TYPE_INT
                  ? fl_value_get_int(args)
                  : Integer(args, "id");
    auto iter = host->planes.find(id);
    if (iter != host->planes.end()) {
      auto &p = *iter->second;
      if (!strcmp(name, "release")) {
        Host::Retire(iter->second);
        host->planes.erase(iter);
      } else if (!strcmp(name, "matches")) {
        result = fl_value_new_bool(p.presented && p.swapped && !p.failed);
      } else if (!strcmp(name, "direct")) {
        result = fl_value_new_bool(p.direct_presented && p.placed && !p.failed);
      } else if (!strcmp(name, "place") && Integer(args, "owner") >= p.owner) {
        p.owner = Integer(args, "owner");
        GtkWidget *view = GTK_WIDGET(host->view);
        gint x = 0, y = 0;
        gtk_widget_translate_coordinates(view, gtk_widget_get_toplevel(view), 0,
                                         0, &x, &y);
        const double scale = gtk_widget_get_scale_factor(view);
        std::lock_guard<std::mutex> lock(p.feedback_lock);
        wl_subsurface_set_position(p.sub,
                                   x + lround(Integer(args, "x") / scale),
                                   y + lround(Integer(args, "y") / scale));
        wp_viewport_set_destination(
            p.viewport, std::max(1L, lround(Integer(args, "width") / scale)),
            std::max(1L, lround(Integer(args, "height") / scale)));
        p.placed = true;
        // A placement must never apply YUV/RGB state to the previous buffer.
        if (p.swapping)
          p.pending_place = true;
        else
          wl_surface_commit(p.surface);
        gtk_widget_queue_draw(view);
      } else if (!strcmp(name, "hide") && Integer(args, "owner") == p.owner) {
        std::lock_guard<std::mutex> lock(p.feedback_lock);
        ++p.sequence;
        p.direct_presented = false;
        p.placed = false;
        wl_subsurface_set_position(p.sub, -20000, -20000);
        gtk_widget_queue_draw(GTK_WIDGET(host->view));
      }
    }
  }
  fl_method_call_respond_success(call, result, nullptr);
}
} // namespace

extern "C" __attribute__((visibility("default"))) bool
bilisail_acquire_wayland_target_v2(int64_t id, bilisail_wayland_target *out) {
  std::lock_guard<std::mutex> lock(planes_lock);
  auto it = available.find(id);
  if (it == available.end())
    return false;
  auto plane = it->second.lock();
  if (!plane)
    return false;
  using Lease = std::shared_ptr<Plane>;
  *out = {plane->display,
          plane->surface,
          plane->width,
          plane->height,
          plane->use_hlg,
          plane->has_drm,
          new Lease(plane),
          [](void *l) { (*static_cast<Lease *>(l))->BeginSwap(); },
          [](void *l, bool ok) {
            (*static_cast<Lease *>(l))->EndSwap(ok);
          },
          [](void *l) {
            g_idle_add(
                [](gpointer v) -> gboolean {
                  delete static_cast<Lease *>(v);
                  return G_SOURCE_REMOVE;
                },
                l);
          },
          plane->sdr,
          nullptr,
          [](void *l) { (*static_cast<Lease *>(l))->Present(); }};
  if (plane->direct)
    out->prepare = [](void *l, const bilisail_dmabuf *image) {
      auto &p = **static_cast<Lease *>(l);
      return !p.failed && p.direct->Prepare(p.display, *image);
    };
  return true;
}

void register_wayland_hdr(FlView *view) {
  auto *host = new Host(GTK_WIDGET(view));
  GdkDisplay *gdk = gtk_widget_get_display(GTK_WIDGET(view));
  if (GDK_IS_WAYLAND_DISPLAY(gdk)) {
    host->display = gdk_wayland_display_get_wl_display(gdk);
    host->registry = wl_display_get_registry(host->display);
    static const wl_registry_listener listener = {
        [](void *h, wl_registry *r, uint32_t n, const char *s, uint32_t v) {
          static_cast<Host *>(h)->Global(r, n, s, v);
        },
        [](void *, wl_registry *, uint32_t) {}};
    wl_registry_add_listener(host->registry, &listener, host);
  }
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto *channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "bilisail/hdr_video", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel, Method, host, [](gpointer h) { delete static_cast<Host *>(h); });
  g_object_set_data_full(G_OBJECT(view), "bilisail-hdr", channel,
                         g_object_unref);
}
