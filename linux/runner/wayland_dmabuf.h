// Wayland objects share GTK's display. GTK dispatches import, presentation
// and release events. The mpv thread alone prepares and flips the next image.
#pragma once

#include "color-management-v1.h"
#include "color-representation-v1.h"
#include "linux-dmabuf-v1.h"
#include "wayland_target.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <memory>
#include <mutex>
#include <set>

namespace {
using Dmabuf = zwp_linux_dmabuf_v1;
using Params = zwp_linux_buffer_params_v1;
using Representation = wp_color_representation_manager_v1;
constexpr uint32_t nv12 = 0x3231564e; // DRM_FORMAT_NV12
constexpr uint32_t bt709 = WP_COLOR_REPRESENTATION_SURFACE_V1_COEFFICIENTS_BT709;
constexpr uint32_t full = WP_COLOR_REPRESENTATION_SURFACE_V1_RANGE_FULL;
constexpr uint32_t limited = WP_COLOR_REPRESENTATION_SURFACE_V1_RANGE_LIMITED;

struct ImportSupport {
  Dmabuf *dmabuf = nullptr;
  Representation *representation = nullptr;
  wp_image_description_v1 *bt1886 = nullptr;
  std::set<uint64_t> modifiers;
  std::set<uint32_t> ranges;
  bool rec709 = false, transfer = false, ready = false;

  ~ImportSupport() {
    if (bt1886)
      wp_image_description_v1_destroy(bt1886);
    if (dmabuf)
      zwp_linux_dmabuf_v1_destroy(dmabuf);
    if (representation)
      wp_color_representation_manager_v1_destroy(representation);
  }
  bool Supported() const {
    return ready && !ranges.empty() && !modifiers.empty();
  }
  void Global(wl_registry *r, uint32_t name, const char *type, uint32_t version) {
    if (!strcmp(type, "zwp_linux_dmabuf_v1") && version >= 3) {
      // v3 advertises explicit format/modifier pairs valid across outputs.
      // Do not infer import support from a device node or a legacy format event.
      dmabuf = static_cast<Dmabuf *>(
          wl_registry_bind(r, name, &zwp_linux_dmabuf_v1_interface, 3));
      static const zwp_linux_dmabuf_v1_listener listener = {
          [](void *, Dmabuf *, uint32_t) {},
          [](void *data, Dmabuf *, uint32_t format, uint32_t hi, uint32_t lo) {
            auto modifier = (uint64_t(hi) << 32) | lo;
            if (format == nv12 && modifier != UINT64_C(0x00ffffffffffffff))
              static_cast<ImportSupport *>(data)->modifiers.insert(modifier);
          }};
      zwp_linux_dmabuf_v1_add_listener(dmabuf, &listener, this);
    } else if (!strcmp(type, "wp_color_representation_manager_v1")) {
      representation = static_cast<Representation *>(wl_registry_bind(
          r, name, &wp_color_representation_manager_v1_interface, 1));
      static const wp_color_representation_manager_v1_listener listener = {
          [](void *, Representation *, uint32_t) {},
          [](void *data, Representation *, uint32_t matrix, uint32_t range) {
            if (matrix == bt709 && (range == full || range == limited))
              static_cast<ImportSupport *>(data)->ranges.insert(range);
          },
          [](void *, Representation *) {}};
      wp_color_representation_manager_v1_add_listener(representation, &listener,
                                                     this);
    }
  }
  void InitColor(wp_color_manager_v1 *manager) {
    if (!rec709 || !transfer)
      return;
    auto *p = wp_color_manager_v1_create_parametric_creator(manager);
    wp_image_description_creator_params_v1_set_tf_named(
        p, WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_BT1886);
    wp_image_description_creator_params_v1_set_primaries_named(
        p, WP_COLOR_MANAGER_V1_PRIMARIES_SRGB);
    bt1886 = wp_image_description_creator_params_v1_create(p);
    static const wp_image_description_v1_listener listener = {
        [](void *, wp_image_description_v1 *, uint32_t, const char *) {},
        [](void *d, wp_image_description_v1 *, uint32_t) {
          static_cast<ImportSupport *>(d)->ready = true;
        }};
    wp_image_description_v1_add_listener(bt1886, &listener, this);
  }
};

// create_immed can disconnect the whole application on unsupported import.
// Use create and a bounded wait on the VO only. A late reply owns no mpv
// state, and destroys its buffer without ever attaching it.
struct Import {
  std::mutex lock;
  std::condition_variable changed;
  bool done = false;
  wl_buffer *buffer = nullptr;
  ~Import() {
    if (buffer)
      wl_buffer_destroy(buffer);
  }
  static void Finish(void *data, Params *params, wl_buffer *buffer) {
    std::unique_ptr<std::shared_ptr<Import>> handle(
        static_cast<std::shared_ptr<Import> *>(data));
    auto &state = **handle;
    zwp_linux_buffer_params_v1_destroy(params);
    std::lock_guard<std::mutex> guard(state.lock);
    state.buffer = buffer;
    state.done = true;
    state.changed.notify_one();
  }
  static wl_buffer *Create(wl_display *display, Dmabuf *factory,
                           const bilisail_dmabuf &image) {
    auto *p = zwp_linux_dmabuf_v1_create_params(factory);
    if (!p)
      return nullptr;
    auto state = std::make_shared<Import>();
    static const zwp_linux_buffer_params_v1_listener listener = {
        Finish, [](void *d, Params *p) { Finish(d, p, nullptr); }};
    zwp_linux_buffer_params_v1_add_listener(
        p, &listener, new std::shared_ptr<Import>(state));
    for (int i = 0; i < 2; i++)
      zwp_linux_buffer_params_v1_add(p, image.fd[i], i, image.offset[i],
                                     image.pitch[i], image.modifier >> 32,
                                     static_cast<uint32_t>(image.modifier));
    zwp_linux_buffer_params_v1_create(p, image.width, image.height, nv12, 0);
    wl_display_flush(display);
    std::unique_lock<std::mutex> guard(state->lock);
    if (!state->changed.wait_for(guard, std::chrono::milliseconds(40),
                                 [&] { return state->done; }))
      return nullptr;
    auto *result = state->buffer;
    state->buffer = nullptr;
    return result;
  }
};

struct ImportedImage {
  wl_buffer *buffer;
  bilisail_dmabuf image;
  std::shared_ptr<std::atomic<int>> in_flight;
  ~ImportedImage() {
    wl_buffer_destroy(buffer);
    image.unref(image.frame);
    --*in_flight;
  }
};

struct DirectPlane {
  std::shared_ptr<ImportSupport> support;
  // Snapshot the negotiated sets on GTK before handing them to the VO.
  const std::set<uint64_t> modifiers;
  const std::set<uint32_t> ranges;
  wp_color_representation_surface_v1 *repr = nullptr;
  std::unique_ptr<ImportedImage> next;
  std::shared_ptr<std::atomic<int>> in_flight =
      std::make_shared<std::atomic<int>>(0);

  explicit DirectPlane(const std::shared_ptr<ImportSupport> &s)
      : support(s), modifiers(s->modifiers), ranges(s->ranges) {}
  ~DirectPlane() {
    if (repr)
      wp_color_representation_surface_v1_destroy(repr);
  }
  bool Prepare(wl_display *display, const bilisail_dmabuf &image) {
    if (next || *in_flight >= 4 || !modifiers.count(image.modifier) ||
        !ranges.count(image.full_range ? full : limited))
      return false;
    auto *buffer = Import::Create(display, support->dmabuf, image);
    if (!buffer)
      return false;
    ++*in_flight;
    next.reset(new ImportedImage{buffer, image, in_flight});
    return true;
  }
  void Attach(wl_surface *surface, wp_color_management_surface_v1 *color) {
    if (!repr) {
      repr = wp_color_representation_manager_v1_get_surface(
          support->representation, surface);
      wp_color_management_surface_v1_set_image_description(
          color, support->bt1886, WP_COLOR_MANAGER_V1_RENDER_INTENT_PERCEPTUAL);
    }
    wp_color_representation_surface_v1_set_coefficients_and_range(
        repr, bt709, next->image.full_range ? full : limited);
    wp_color_representation_surface_v1_set_chroma_location(
        repr, next->image.centered
                  ? WP_COLOR_REPRESENTATION_SURFACE_V1_CHROMA_LOCATION_TYPE_1
                  : WP_COLOR_REPRESENTATION_SURFACE_V1_CHROMA_LOCATION_TYPE_0);
    // The compositor may release this buffer after the plane, VO and player
    // have gone. No callback refers to any of those objects.
    static const wl_buffer_listener listener = {
        [](void *d, wl_buffer *) { delete static_cast<ImportedImage *>(d); }};
    auto *buffer = next->buffer;
    wl_buffer_add_listener(buffer, &listener, next.release());
    wl_surface_attach(surface, buffer, 0, 0);
    wl_surface_damage(surface, 0, 0, INT32_MAX, INT32_MAX);
  }
  void RestoreRgb(wp_color_management_surface_v1 *color) {
    if (!repr)
      return;
    wp_color_representation_surface_v1_destroy(repr);
    repr = nullptr;
    wp_color_management_surface_v1_unset_image_description(color);
  }
};
} // namespace
