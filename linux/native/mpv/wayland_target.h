// Shared by the GTK host and the pinned libmpv Wayland context. The VO holds
// a lease until its last EGL swap and must release it on every exit path.
#pragma once
#include <stdbool.h>
#include <stdint.h>
struct wl_display;
struct wl_surface;
struct bilisail_wayland_target {
  struct wl_display *display;
  struct wl_surface *surface;
  int width, height;
  bool hlg, has_drm;
  void *lease;
  void (*before_swap)(void *lease);
  void (*swap_result)(void *lease, bool success);
  void (*release)(void *lease);
};
typedef bool (*bilisail_acquire_target)(int64_t,
                                        struct bilisail_wayland_target *);
