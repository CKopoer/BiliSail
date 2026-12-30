// SPDX-License-Identifier: LGPL-2.1-or-later
// Included by the Windows-only mpv SDK build, in video/out/vo_gpu_next.c.
#include <stdatomic.h>

#include "video/out/d3d11/context.h"

// Both pointers are borrowed only until the callback returns. The host may
// handle an individual swapchain, or decline and leave the frame to gpu-next.
typedef int (*bilisail_processor)(void *chain, void *texture, uint32_t slice,
                                 int width, int height);
static _Atomic(bilisail_processor) bilisail_blt;

__declspec(dllexport)
void mpv_bilisail_set_processor_v1(bilisail_processor process)
{
    atomic_store(&bilisail_blt, process);
}

static bool bilisail_render(struct ra_ctx *ctx, struct vo_frame *frame)
{
    bilisail_processor process = atomic_load(&bilisail_blt);
    if (!process || !ctx->opts.composition)
        return false;

    IDXGISwapChain *chain = ra_d3d11_ctx_get_swapchain(ctx);
    if (!chain)
        return false;

    // The processor implements only limited range, progressive BT.709 with
    // square pixels. Do not lose film grain, crop, rotation or HDR metadata.
    struct mp_image *img = frame->current;
    bool supported = img && img->imgfmt == IMGFMT_D3D11 &&
        !frame->display_synced && !(img->fields & MP_IMGFIELD_INTERLACED) &&
        !img->dovi && !img->film_grain && !img->icc_profile &&
        !img->params.rotate && !img->params.vflip && !img->params.stereo3d &&
        img->params.p_w == img->params.p_h &&
        img->params.crop.x0 == 0 && img->params.crop.y0 == 0 &&
        (!img->params.crop.x1 || img->params.crop.x1 == img->w) &&
        (!img->params.crop.y1 || img->params.crop.y1 == img->h) &&
        img->params.repr.sys == PL_COLOR_SYSTEM_BT_709 &&
        img->params.repr.levels == PL_COLOR_LEVELS_LIMITED &&
        img->params.color.primaries == PL_COLOR_PRIM_BT_709 &&
        (img->params.chroma_location == PL_CHROMA_UNKNOWN ||
         img->params.chroma_location == PL_CHROMA_LEFT) &&
        (img->params.color.transfer == PL_COLOR_TRC_BT_1886 ||
         img->params.color.transfer == PL_COLOR_TRC_GAMMA22);
    int handled = supported
        ? process(chain, img->planes[0], (uintptr_t) img->planes[1], img->w, img->h)
        : process(chain, NULL, 0, 0, 0);
    IDXGISwapChain_Release(chain);
    return handled != 0;
}
