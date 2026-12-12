package dev.bilisail.bilisail

import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Test

@UnstableApi
class DolbyFailureTest {
    @Test fun onlyExpiredOrDeniedHttpReadsTriggerUrlRefresh() {
        val badStatus = PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS
        for (status in listOf(403, 410)) {
            assertEquals("networkRejected", dolbyFailureKind(badStatus, status))
        }
        for (status in listOf(404, 503, null)) {
            assertEquals("networkRead", dolbyFailureKind(badStatus, status))
        }
        for (code in listOf(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT)) {
            assertEquals("networkRead", dolbyFailureKind(code, null))
        }
    }

    @Test fun outputErrorsAreDistinctFromDecodeAndLocalFileFailures() {
        for (code in listOf(PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED,
            PlaybackException.ERROR_CODE_AUDIO_TRACK_WRITE_FAILED,
            PlaybackException.ERROR_CODE_AUDIO_TRACK_OFFLOAD_INIT_FAILED,
            PlaybackException.ERROR_CODE_AUDIO_TRACK_OFFLOAD_WRITE_FAILED)) {
            assertEquals("audioOutput", dolbyFailureKind(code, null))
        }
        for (code in listOf(PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND,
            PlaybackException.ERROR_CODE_IO_NO_PERMISSION,
            PlaybackException.ERROR_CODE_IO_UNSPECIFIED)) {
            assertEquals("nativePlayback", dolbyFailureKind(code, null))
        }
    }
}
