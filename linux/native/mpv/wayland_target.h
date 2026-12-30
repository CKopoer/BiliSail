// Shared by the GTK host and the pinned libmpv Wayland context. The VO holds
// a lease until its last EGL swap and must release it on every exit path.
#pragma once
#include <stdbool.h>
#include <stdint.h>
struct wl_display;
struct wl_surface;
// One composed VA-API NV12 layer. The fds are borrowed only for prepare().
// On success the host owns frame until wl_buffer.release, including after
// the VO is destroyed. The image retains its AVHWFramesContext and device.
struct bilisail_dmabuf {
  int fd[2];
  uint32_t offset[2], pitch[2], width, height;
  uint64_t modifier;
  bool full_range, centered;
  void *frame;
  void (*unref)(void *frame);
};
struct bilisail_wayland_target {
  struct wl_display *display;
  struct wl_surface *surface;
  int width, height;
  bool hlg, has_drm;
  void *lease;
  void (*before_swap)(void *lease);
  void (*swap_result)(void *lease, bool success);
  void (*release)(void *lease);
  bool sdr;
  bool (*prepare)(void *lease, const struct bilisail_dmabuf *image);
  void (*present)(void *lease);
};
#ifdef BILISAIL_VA_IMPORT
#include <va/va_drmcommon.h>
// Reject auxiliary/compression planes and implicit modifiers. The compositor
// must also advertise this exact NV12/modifier pair before we send any fds.
static inline bool
bilisail_nv12(const VADRMPRIMESurfaceDescriptor *d, uint32_t w, uint32_t h,
             struct bilisail_dmabuf *out) {
  if (w < 2 || h < 2 || w > 16384 || h > 16384 || (w | h) & 1 ||
      d->fourcc != VA_FOURCC_NV12 || d->num_layers != 1 ||
      d->layers[0].drm_format != VA_FOURCC_NV12 ||
      d->layers[0].num_planes != 2 || d->width < w || d->height < h ||
      d->num_objects == 0 || d->num_objects > 2)
    return false;
  out->width = w;
  out->height = h;
  for (int i = 0; i < 2; ++i) {
    uint32_t j = d->layers[0].object_index[i];
    uint32_t pitch = d->layers[0].pitch[i];
    uint32_t offset = d->layers[0].offset[i];
    if (j >= d->num_objects || d->objects[j].fd < 0 || pitch < w ||
        (uint64_t)offset + (uint64_t)pitch * (h >> i) > d->objects[j].size)
      return false;
    uint64_t modifier = d->objects[j].drm_format_modifier;
    if (modifier == UINT64_C(0x00ffffffffffffff) ||
        (i != 0 && modifier != out->modifier))
      return false;
    out->modifier = modifier;
    out->fd[i] = d->objects[j].fd;
    out->offset[i] = offset;
    out->pitch[i] = pitch;
  }
  return true;
}
#endif
typedef bool (*bilisail_acquire_target)(int64_t,
                                        struct bilisail_wayland_target *);
