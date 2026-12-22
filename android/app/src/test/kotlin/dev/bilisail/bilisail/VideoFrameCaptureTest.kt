package dev.bilisail.bilisail

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import com.alexmercerind.media_kit_video.VideoFrameCapture
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@UnstableApi
class VideoFrameCaptureTest {
    @Test fun surfaceReadbackBoundsTheBitmapBeforeAllocation() {
        assertTrue(VideoFrameCapture.supportsSize(4096, 2304))
        assertTrue(VideoFrameCapture.supportsSize(2160, 3840))
        assertFalse(VideoFrameCapture.supportsSize(4096, 2305))
        assertFalse(VideoFrameCapture.supportsSize(0, 1080))
        assertFalse(VideoFrameCapture.supportsSize(65536, 65536))
    }

    @Test fun onlyKnownHdrTransfersWithSystemToneMappingAreEligible() {
        val hevc = MimeTypes.VIDEO_H265
        for (transfer in listOf(C.COLOR_TRANSFER_ST2084, C.COLOR_TRANSFER_HLG)) {
            assertFalse(supportsFrameExport(33, hevc, transfer, false, false))
            assertTrue(supportsFrameExport(34, hevc, transfer, true, false))
            assertFalse(supportsFrameExport(36, MimeTypes.VIDEO_DOLBY_VISION, transfer, true, false))
        }
        assertTrue(supportsFrameExport(29, hevc, C.COLOR_TRANSFER_SDR, false, false))
        assertTrue(supportsFrameExport(29, hevc, null, false, false))
        assertFalse(supportsFrameExport(36, hevc, Format.NO_VALUE, true, false))
        assertFalse(supportsFrameExport(36, hevc, C.COLOR_TRANSFER_SDR, false, true))
        assertFalse(supportsFrameExport(36, null, null, false, false))
    }
}
