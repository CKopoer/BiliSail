package dev.bilisail.bilisail

import java.io.EOFException
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class VodRangeWindowTest {
    @Test fun independentTracksReportWholeLengthAndClampTheTail() {
        val video = VodRangeWindow(0, -1)
        val audio = VodRangeWindow(0, -1)
        video.accept(4, 206, "bytes 0-3/15", 4)
        audio.accept(4, 206, "bytes 0-2/3", 3)
        assertEquals(15L, video.remaining)
        assertEquals(3L, audio.remaining)
        video.advance(1)
        assertEquals(3L, video.segmentRemaining)
        audio.advance(3)
        assertEquals(0L, audio.remaining)
        video.advance(3)
        assertEquals(4L, video.position)
        assertEquals(8L, video.nextLength(8))
        video.accept(8, 206, "bytes 4-11/15", 8)
        video.advance(8)
        assertEquals(3L, video.nextLength(8))
        video.accept(3, 206, "bytes 12-14/15", 3)
        video.advance(3)
        assertEquals(0L, video.remaining)
    }

    @Test fun seekKeepsCallerLengthAndContinuesFromActualEnd() {
        val window = VodRangeWindow(30, 6)
        window.accept(4, 206, "bytes 30-31/100", 2)
        assertEquals(6L, window.remaining)
        window.advance(2)
        assertEquals(32L, window.position)
        assertEquals(4L, window.nextLength(8))
        window.accept(4, 206, "bytes 32-35/100", null)
        window.advance(4)
        assertEquals(0L, window.remaining)
    }

    @Test fun aServerIgnoringTheFirstRangeCanStreamToEof() {
        val known = VodRangeWindow(0, -1)
        known.accept(4, 200, null, 20)
        assertEquals(20L, known.segmentRemaining)
        val unknown = VodRangeWindow(0, -1)
        unknown.accept(4, 200, null, null)
        unknown.advance(10)
        unknown.advance(-1)
        assertEquals(0L, unknown.remaining)
    }

    @Test fun ignoredRangeAfterSeekOrMidStreamSkipsOnlyOnce() {
        val window = VodRangeWindow(20, -1)
        assertEquals(0L, window.accept(4, 206, "bytes 20-23/100", 4))
        window.advance(4)
        assertEquals(24L, window.accept(8, 200, null, 100))
        assertEquals(76L, window.segmentRemaining)
        window.advance(76)
        assertEquals(0L, window.remaining)

        val bounded = VodRangeWindow(50, 30)
        assertEquals(50L, bounded.accept(4, 200, null, 100))
        assertEquals(30L, bounded.segmentRemaining)
        bounded.advance(30)
        assertEquals(0L, bounded.remaining)
    }

    @Test fun longStreamAdvancesAcrossFourGiBWithoutHolesOrAnExtraRead() {
        val size = 5L * 1024 * 1024 * 1024 + 97
        val window = VodRangeWindow(0, -1)
        var offset = 0L
        while (offset < size) {
            val length = window.nextLength(if (offset == 0L) 204800 else 409600)
            val end = minOf(offset + length, size)
            assertEquals(0L, window.accept(length, 206, "bytes $offset-${end - 1}/$size", end - offset))
            window.advance((end - offset).toInt())
            offset = end
            assertEquals(offset, window.position)
            assertEquals(size - offset, window.remaining)
        }
        assertEquals(0L, window.nextLength(409600))
    }

    @Test fun unknownTotalCanTerminateWithMedia3EndOfFileResponse() {
        val window = VodRangeWindow(8, -1)
        window.accept(4, 206, "bytes 8-11/*", 4)
        window.advance(4)
        window.accept(4, 416, "bytes */12", null)
        assertEquals(0L, window.remaining)
    }

    @Test fun aRangeRejectionCannotSilentlyTruncatePlayback() {
        for (range in listOf(null, "bytes */0", "bytes */15")) {
            assertThrows(IOException::class.java) { VodRangeWindow(12, -1).accept(4, 416, range, null) }
        }
        val window = VodRangeWindow(8, -1)
        window.accept(4, 206, "bytes 8-11/20", 4)
        window.advance(4)
        assertThrows(IOException::class.java) { window.accept(4, 416, "bytes */12", null) }
    }

    @Test fun rejectInvalidOffsetsTruncationAndLengthChanges() {
        for (range in listOf(null, "bytes 1-3/10", "bytes 0-4/10", "bytes 0-3/3")) {
            assertThrows(IOException::class.java) { VodRangeWindow(0, -1).accept(4, 206, range, null) }
        }
        val window = VodRangeWindow(0, -1)
        window.accept(4, 206, "bytes 0-3/10", 4)
        window.advance(2)
        assertThrows(EOFException::class.java) { window.advance(-1) }
        window.advance(2)
        assertThrows(IOException::class.java) { window.accept(4, 206, "bytes 4-7/9", 4) }
        assertThrows(IOException::class.java) { window.accept(4, 206, "bytes 4-7/10", 3) }
    }
}
