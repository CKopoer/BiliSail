// SPDX-License-Identifier: LGPL-2.1-or-later
// Built inside mpv. The GTK runner owns the Wayland connection, surface
// role and image description. Only this VO thread owns its EGL objects.
#include "context.h"
#include "egl_helpers.h"
#include "sub/draw_bmp.h"
#include "video/vaapi.h"
#include "video/out/gpu/ra.h"
#define BILISAIL_VA_IMPORT
#include "wayland_target.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wayland-egl.h>

struct priv {
  GL gl;
  struct bilisail_wayland_target target;
  EGLDisplay display;
  EGLContext context;
  EGLSurface surface;
  struct wl_egl_window *window;
  bool prepared;
};

static void unref_image(void *frame) { talloc_free(frame); }

// Probe the very image selected by gpu-next. The fallback uses that same
// queued image, VA context and clock. No extra decoder or top-level window.
static bool prepare_direct(struct ra_ctx *ctx, struct vo_frame *frame) {
  struct priv *p = ctx->priv;
  struct mp_image *img = frame->current;
  if (!p->target.prepare || !p->target.sdr || !img ||
      img->imgfmt != IMGFMT_VAAPI || !img->hwctx || !img->bilisail_bt709 ||
      img->params.hw_subfmt != IMGFMT_NV12 || img->params.vflip ||
      img->params.rotate || img->params.stereo3d || img->params.force_window ||
      img->params.repr.sys != PL_COLOR_SYSTEM_BT_709 ||
      img->params.color.primaries != PL_COLOR_PRIM_BT_709 ||
      img->params.color.transfer != PL_COLOR_TRC_BT_1886 ||
      (img->params.repr.levels != PL_COLOR_LEVELS_LIMITED &&
       img->params.repr.levels != PL_COLOR_LEVELS_FULL) ||
      (img->params.chroma_location != PL_CHROMA_LEFT &&
       img->params.chroma_location != PL_CHROMA_CENTER) ||
      img->fields & MP_IMGFIELD_INTERLACED || img->dovi ||
      img->enhancement_layer || img->film_grain || img->icc_profile ||
      frame->display_synced || img->w != ctx->vo->dwidth ||
      img->h != ctx->vo->dheight)
    return false;

  struct mp_rect src, dst, full = {0, 0, img->w, img->h};
  struct mp_osd_res osd;
  vo_get_src_dst_rects(ctx->vo, &src, &dst, &osd);
  if (!mp_rect_equals(&full, &src) || !mp_rect_equals(&full, &dst))
    return false;
  if (ctx->vo->osd) {
    struct sub_bitmap_list *subs = osd_render(ctx->vo->osd, osd, img->pts, 0,
                                             mp_draw_sub_formats);
    bool overlay = subs && subs->num_items;
    talloc_free(subs);
    if (overlay)
      return false;
  }

  VADisplay display = ra_get_native_resource(ctx->ra, "VADisplay");
  VASurfaceID id = va_surface_id(img);
  VADRMPRIMESurfaceDescriptor desc = {0};
  if (!display || id == VA_INVALID_ID ||
      vaSyncSurface(display, id) != VA_STATUS_SUCCESS ||
      vaExportSurfaceHandle(display, id, VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2,
                            VA_EXPORT_SURFACE_COMPOSED_LAYERS |
                                VA_EXPORT_SURFACE_READ_ONLY,
                            &desc) != VA_STATUS_SUCCESS) {
    p->target.prepare = NULL;
    return false;
  }
  struct bilisail_dmabuf buffer = {
      .full_range = img->params.repr.levels == PL_COLOR_LEVELS_FULL,
      .centered = img->params.chroma_location == PL_CHROMA_CENTER,
      .unref = unref_image};
  if (bilisail_nv12(&desc, img->w, img->h, &buffer)) {
    buffer.frame = mp_image_new_ref(img);
    p->prepared = buffer.frame && p->target.prepare(p->target.lease, &buffer);
    if (!p->prepared)
      talloc_free(buffer.frame);
  }
  for (int n = 0; n < desc.num_objects && n < 4; n++)
    if (desc.objects[n].fd >= 0)
      close(desc.objects[n].fd);
  if (!p->prepared)
    p->target.prepare = NULL;
  return p->prepared;
}

static void swap(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv;
  if (p->prepared) {
    p->prepared = false;
    p->target.present(p->target.lease);
    return;
  }
  p->target.before_swap(p->target.lease);
  p->target.swap_result(p->target.lease,
                        eglSwapBuffers(p->display, p->surface) == EGL_TRUE);
}

static pl_color_space_t preferred(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv;
  if (p->target.sdr)
    return pl_color_space_srgb;
  return p->target.hlg ? pl_color_space_bt2020_hlg : pl_color_space_hdr10;
}

static bool set_color(struct ra_ctx *ctx, struct mp_image_params *params) {
  if (!params)
    return false;
  params->color = preferred(ctx);
  return true;
}

static void uninit(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv;
  ra_gl_ctx_uninit(ctx);
  if (p->context) {
    eglMakeCurrent(p->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroyContext(p->display, p->context);
  }
  if (p->surface)
    eglDestroySurface(p->display, p->surface);
  if (p->window)
    wl_egl_window_destroy(p->window);
  if (p->target.release)
    p->target.release(p->target.lease);
  // eglTerminate would invalidate other contexts on GTK's shared display.
}

static bool init(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv = talloc_zero(ctx, struct priv);
  if (ctx->opts.probing || ctx->vo->opts->WinID <= 0)
    return false;
  bilisail_acquire_target acquire = (bilisail_acquire_target)dlsym(
      RTLD_DEFAULT, "bilisail_acquire_wayland_target_v2");
  if (!acquire || !acquire(ctx->vo->opts->WinID, &p->target))
    return false;
  p->display = mpegl_get_display(EGL_PLATFORM_WAYLAND_EXT,
                                 "EGL_EXT_platform_wayland", p->target.display);
  if (!p->display || !eglInitialize(p->display, NULL, NULL) ||
      !eglBindAPI(EGL_OPENGL_ES_API))
    goto fail;
  EGLConfig config;
  EGLint count;
  const EGLint bits = p->target.sdr ? 8 : 10;
  const EGLint cfg[] = {EGL_SURFACE_TYPE,
                        EGL_WINDOW_BIT,
                        EGL_RENDERABLE_TYPE,
                        EGL_OPENGL_ES3_BIT,
                        EGL_RED_SIZE,
                        bits,
                        EGL_GREEN_SIZE,
                        bits,
                        EGL_BLUE_SIZE,
                        bits,
                        EGL_NONE};
  const EGLint attrs[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
  if (!eglChooseConfig(p->display, cfg, &config, 1, &count) || !count)
    goto fail;
  p->context = eglCreateContext(p->display, config, EGL_NO_CONTEXT, attrs);
  p->window = wl_egl_window_create(p->target.surface, p->target.width,
                                   p->target.height);
  if (!p->context || !p->window)
    goto fail;
  p->surface = mpegl_create_window_surface(p->display, config, p->window);
  if (!p->surface ||
      !eglMakeCurrent(p->display, p->surface, p->surface, p->context))
    goto fail;
  mpegl_load_functions(&p->gl, ctx->log);
  const bool software = p->gl.mpgl_caps & MPGL_CAP_SW;
  const char *forced = getenv("LIBGL_ALWAYS_SOFTWARE");
  if (software && forced && !strcmp(forced, "1"))
    ctx->opts.allow_sw = true;
  if (!ra_gl_ctx_init(ctx, &p->gl,
                      (struct ra_ctx_params){.preferred_csp = preferred,
                                             .set_color = set_color,
                                             .swap_buffers = swap}))
    goto fail;
  // Software Weston can advertise dmabuf despite having no usable VA display.
  if (p->target.has_drm && !software)
    ra_add_native_resource(ctx->ra, "wl", p->target.display);
  eglSwapInterval(p->display, 0);
  return true;
fail:
  uninit(ctx);
  return false;
}

static bool reconfig(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv;
  ctx->vo->dwidth = p->target.width;
  ctx->vo->dheight = p->target.height;
  ra_gl_ctx_resize(ctx->swapchain, ctx->vo->dwidth, ctx->vo->dheight, 0);
  return true;
}

static int control(struct ra_ctx *ctx, int *events, int request, void *arg) {
  return VO_NOTIMPL;
}

const struct ra_ctx_fns ra_ctx_bilisail_wayland = {
    .type = "opengl",
    .name = "bilisail-wayland",
    .description = "Embedded Wayland",
    .prepare_direct = prepare_direct,
    .init = init,
    .uninit = uninit,
    .reconfig = reconfig,
    .control = control,
};
