// SPDX-License-Identifier: LGPL-2.1-or-later
// This file builds inside the pinned Darwin libmpv. The handle is retained for
// the lifetime of this VO, independent of Flutter view or window transitions.
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

#include <libavutil/frame.h>
#include <libavutil/hwcontext.h>
#include "osdep/timer.h"
#include "video/hwdec.h"
#include "video/mp_image.h"
#include "vo.h"

@protocol BiliSailVideoSink <NSObject>
- (void)bilisailSubmit:(CMSampleBufferRef)sample transfer:(NSString *)transfer;
- (void)bilisailReset;
@end

struct priv {
    id<BiliSailVideoSink> sink;
    struct mp_hwdec_ctx hw;
    struct mp_image_params target;
    CMSampleBufferRef next;
    NSString *transfer;
    bool saw_frame;
    bool rejected;
};

static int preinit(struct vo *vo)
{
    struct priv *p = vo->priv;
    if (vo->opts->WinID <= 0)
        return -1;
    id sink = (id)(intptr_t)vo->opts->WinID;
    if (![sink respondsToSelector:@selector(bilisailSubmit:transfer:)] ||
        ![sink respondsToSelector:@selector(bilisailReset)])
        return -1;
    p->hw = (struct mp_hwdec_ctx) {
        .driver_name = "videotoolbox",
        .hw_imgfmt = IMGFMT_VIDEOTOOLBOX,
    };
    if (av_hwdevice_ctx_create(&p->hw.av_device_ref, AV_HWDEVICE_TYPE_VIDEOTOOLBOX,
                               NULL, NULL, 0) < 0)
        return -1;
    p->sink = [sink retain];
    vo->hwdec_devs = hwdec_devices_create();
    hwdec_devices_add(vo->hwdec_devs, &p->hw);
    // Let CoreMedia queue about two 60 Hz frames. mpv still determines each
    // deadline and applies its own late frame dropping policy.
    vo_set_queue_params(vo, MP_TIME_MS_TO_NS(32), 1);
    return 0;
}

static bool has_attachment(CVPixelBufferRef pixels, CFStringRef key, CFTypeRef value)
{
    CVAttachmentMode mode;
    CFTypeRef actual = CVBufferGetAttachment(pixels, key, &mode);
    return actual && mode == kCVAttachmentMode_ShouldPropagate && CFEqual(actual, value);
}

// Require agreement between the mpv frame and the *actual* pixel buffer.
// Do not synthesize tags or reinterpret a 10-bit base layer as Dolby Vision.
static NSString *transfer_for_frame(struct mp_image *image, CVPixelBufferRef pixels)
{
    const struct mp_image_params *params = &image->params;
    for (int i = 0; i < image->num_ff_side_data; ++i) {
        switch (image->ff_side_data[i].type) {
        case AV_FRAME_DATA_DOVI_METADATA:
        case AV_FRAME_DATA_DOVI_RPU_BUFFER:
        case AV_FRAME_DATA_DYNAMIC_HDR_PLUS:
        case AV_FRAME_DATA_DYNAMIC_HDR_VIVID:
            return nil;
        }
    }
    if (image->dovi || params->repr.dovi || image->film_grain || image->icc_profile ||
        image->fields & MP_IMGFIELD_INTERLACED || params->vflip || params->rotate ||
        (mp_image_crop_valid(params) && (params->crop.x0 || params->crop.y0 ||
            params->crop.x1 != image->w || params->crop.y1 != image->h)) ||
        CVPixelBufferGetWidth(pixels) != image->w || CVPixelBufferGetHeight(pixels) != image->h)
        return nil;

    OSType format = CVPixelBufferGetPixelFormatType(pixels);
    if (format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
        format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        bool full = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
        if (params->repr.sys == PL_COLOR_SYSTEM_BT_709 &&
            params->repr.levels == (full ? PL_COLOR_LEVELS_FULL : PL_COLOR_LEVELS_LIMITED) &&
            params->color.primaries == PL_COLOR_PRIM_BT_709 &&
            params->color.transfer == PL_COLOR_TRC_BT_1886 &&
            has_attachment(pixels, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2) &&
            has_attachment(pixels, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2) &&
            has_attachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2))
            return @"srgb"; // The SDR display family. The buffer retains its original BT.709 tags.
        return nil;
    }
    if (format != kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
        params->repr.sys != PL_COLOR_SYSTEM_BT_2020_NC ||
        params->repr.levels != PL_COLOR_LEVELS_LIMITED ||
        params->color.primaries != PL_COLOR_PRIM_BT_2020 ||
        !has_attachment(pixels, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020) ||
        !has_attachment(pixels, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020))
        return nil;
    if (params->color.transfer == PL_COLOR_TRC_HLG &&
        has_attachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG))
        return @"hlg";
    if (params->color.transfer == PL_COLOR_TRC_PQ &&
        has_attachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ)) {
        // Both static HDR10 metadata records must make it to CoreMedia.
        CVAttachmentMode mastering, light;
        CFTypeRef display = CVBufferGetAttachment(pixels, kCVImageBufferMasteringDisplayColorVolumeKey, &mastering);
        CFTypeRef levels = CVBufferGetAttachment(pixels, kCVImageBufferContentLightLevelInfoKey, &light);
        if (display && levels && mastering == kCVAttachmentMode_ShouldPropagate &&
            light == kCVAttachmentMode_ShouldPropagate && CFGetTypeID(display) == CFDataGetTypeID() &&
            CFGetTypeID(levels) == CFDataGetTypeID() && CFDataGetLength(display) == 24 &&
            CFDataGetLength(levels) == 4)
            return @"pq";
    }
    return nil;
}

static CMSampleBufferRef wrap_frame(CVPixelBufferRef pixels, struct vo_frame *frame)
{
    // Darwin mpv and the layer's default host clock both use mach_absolute_time.
    // Restore only mpv's startup offset. Never schedule from media PTS, which
    // would bypass mpv's speed, seek and audio clock corrections.
    int64_t raw = mp_raw_time_ns();
    bool timed = frame->pts > 0 && !frame->still && !frame->redraw;
    int64_t deadline = timed ? raw - mp_time_ns_from_raw_time(raw) + frame->pts : raw;
    CMSampleTimingInfo timing = {
        .duration = kCMTimeInvalid,
        .presentationTimeStamp = CMTimeMake(deadline, 1000000000),
        .decodeTimeStamp = kCMTimeInvalid,
    };
    CMVideoFormatDescriptionRef format = NULL;
    CMSampleBufferRef sample = NULL;
    if (CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixels, &format) != noErr)
        return NULL;
    OSStatus result = CMSampleBufferCreateReadyWithImageBuffer(NULL, pixels, format, &timing, &sample);
    CFRelease(format);
    if (result != noErr)
        return NULL;
    if (timed)
        return sample;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
    if (!attachments || CFArrayGetCount(attachments) != 1) {
        CFRelease(sample);
        return NULL;
    }
    CFMutableDictionaryRef first = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
    CFDictionarySetValue(first, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    return sample;
}

static bool draw_frame(struct vo *vo, struct vo_frame *frame)
{
    struct priv *p = vo->priv;
    struct mp_image *image = frame->current;
    if (!image || frame->repeat || p->rejected)
        return VO_TRUE;
    CVPixelBufferRef pixels = image->imgfmt == IMGFMT_VIDEOTOOLBOX
        ? (CVPixelBufferRef)image->planes[3] : NULL;
    // A VO swap can deliver the old decoder's last software frame while the
    // new device is being bound. Never present it or relax the color checks.
    bool first = !p->saw_frame;
    p->saw_frame = true;
    if (first && image->imgfmt != IMGFMT_VIDEOTOOLBOX)
        return VO_FALSE;
    p->transfer = pixels ? transfer_for_frame(image, pixels) : nil;
    if (p->transfer)
        p->next = wrap_frame(pixels, frame);
    if (!p->next) {
        p->rejected = true;
        [p->sink bilisailSubmit:NULL transfer:@""];
        MP_WARN(vo, "Frame not suitable for direct VideoToolbox output.\n");
        return VO_FALSE;
    }
    mp_mutex_lock(&vo->params_mutex);
    p->target = image->params;
    vo->target_params = &p->target;
    mp_mutex_unlock(&vo->params_mutex);
    return VO_TRUE;
}

static void flip_page(struct vo *vo)
{
    struct priv *p = vo->priv;
    if (p->next) {
        @autoreleasepool {
            [p->sink bilisailSubmit:p->next transfer:p->transfer];
        }
        CFRelease(p->next);
        p->next = NULL;
    }
}

static int control(struct vo *vo, uint32_t request, void *data)
{
    struct priv *p = vo->priv;
    if (request == VOCTRL_RESET) {
        [p->sink bilisailReset];
        return VO_TRUE;
    }
    return VO_NOTIMPL;
}

static int query_format(struct vo *vo, int format)
{
    // Let mpv report a decoder fallback to draw_frame without uploading a
    // software frame or destroying the video track before the VO is restored.
    return format == IMGFMT_VIDEOTOOLBOX || !IMGFMT_IS_HWACCEL(format);
}

static int reconfig(struct vo *vo, struct mp_image_params *params)
{
    return 0;
}

static void uninit(struct vo *vo)
{
    struct priv *p = vo->priv;
    if (p->next)
        CFRelease(p->next);
    hwdec_devices_remove(vo->hwdec_devs, &p->hw);
    hwdec_devices_destroy(vo->hwdec_devs);
    av_buffer_unref(&p->hw.av_device_ref);
    [p->sink release];
}

const struct vo_driver video_out_apple_samplebuffer = {
    .description = "Embedded VideoToolbox sample buffer display",
    .name = "apple-samplebuffer",
    .preinit = preinit,
    .query_format = query_format,
    .control = control,
    .draw_frame = draw_frame,
    .flip_page = flip_page,
    .reconfig = reconfig,
    .uninit = uninit,
    .priv_size = sizeof(struct priv),
};
