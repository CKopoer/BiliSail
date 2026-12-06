// SPDX-License-Identifier: LGPL-2.1-or-later
// Built inside mpv. The GTK runner owns the Wayland connection, surface
// role and image description. Only this VO thread owns its EGL objects.
#include "context.h"
#include "egl_helpers.h"
#include "video/out/gpu/ra.h"
#include "wayland_target.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <dlfcn.h>
#include <wayland-egl.h>

struct priv {
  GL gl;
  struct bilisail_wayland_target target;
  EGLDisplay display;
  EGLContext context;
  EGLSurface surface;
  struct wl_egl_window *window;
};

static void swap(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv;
  p->target.before_swap(p->target.lease);
  p->target.swap_result(p->target.lease,
                        eglSwapBuffers(p->display, p->surface) == EGL_TRUE);
}

static pl_color_space_t preferred(struct ra_ctx *ctx) {
  struct priv *p = ctx->priv;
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
      RTLD_DEFAULT, "bilisail_acquire_wayland_target");
  if (!acquire || !acquire(ctx->vo->opts->WinID, &p->target))
    return false;
  p->display = mpegl_get_display(EGL_PLATFORM_WAYLAND_EXT,
                                 "EGL_EXT_platform_wayland", p->target.display);
  if (!p->display || !eglInitialize(p->display, NULL, NULL) ||
      !eglBindAPI(EGL_OPENGL_ES_API))
    goto fail;
  EGLConfig config;
  EGLint count;
  const EGLint cfg[] = {EGL_SURFACE_TYPE,
                        EGL_WINDOW_BIT,
                        EGL_RENDERABLE_TYPE,
                        EGL_OPENGL_ES3_BIT,
                        EGL_RED_SIZE,
                        10,
                        EGL_GREEN_SIZE,
                        10,
                        EGL_BLUE_SIZE,
                        10,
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
  if (!ra_gl_ctx_init(ctx, &p->gl,
                      (struct ra_ctx_params){.preferred_csp = preferred,
                                             .set_color = set_color,
                                             .swap_buffers = swap}))
    goto fail;
  if (p->target.has_drm)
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
    .description = "Embedded Wayland HDR",
    .init = init,
    .uninit = uninit,
    .reconfig = reconfig,
    .control = control,
};
