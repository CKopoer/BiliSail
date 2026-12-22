package com.alexmercerind.media_kit_video;

import android.graphics.Bitmap;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.view.PixelCopy;
import android.view.Surface;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;

/** One user-initiated read of the video buffer, shared by MediaCodec and Media3. */
public final class VideoFrameCapture {
    private VideoFrameCapture() {}

    public static boolean supportsSize(int width, int height) {
        return width > 0 && height > 0 && (long) width * height <= 4096 * 2304;
    }

    public static void capture(Surface surface, int width, int height, MethodChannel.Result reply) {
        if (Build.VERSION.SDK_INT < 24 || surface == null || !surface.isValid()
                || !supportsSize(width, height)) {
            reply.success(null);
            return;
        }
        // Older Android versions may block the caller while waiting for the buffer.
        HandlerThread worker = new HandlerThread("BiliSail video capture");
        worker.start();
        Handler handler = new Handler(worker.getLooper());
        handler.post(() -> {
            Bitmap bitmap = null;
            try {
                bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
                Bitmap frame = bitmap;
                PixelCopy.request(surface, frame, status -> {
                    byte[] jpeg = null;
                    try {
                        if (status == PixelCopy.SUCCESS) {
                            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                            if (frame.compress(Bitmap.CompressFormat.JPEG, 95, bytes)) {
                                jpeg = bytes.toByteArray();
                            }
                        }
                    } catch (RuntimeException | OutOfMemoryError ignored) {
                        // Encoding is optional even when playback still fits in memory.
                    } finally {
                        frame.recycle();
                        worker.quitSafely();
                    }
                    reply.success(jpeg);
                }, handler);
            } catch (RuntimeException | OutOfMemoryError ignored) {
                // A seek, source change or close can invalidate the borrowed surface.
                if (bitmap != null) bitmap.recycle();
                worker.quitSafely();
                reply.success(null);
            }
        });
    }
}
