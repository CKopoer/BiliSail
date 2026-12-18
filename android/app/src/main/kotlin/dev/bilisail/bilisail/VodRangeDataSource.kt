package dev.bilisail.bilisail

import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.HttpUtil
import java.io.EOFException
import java.io.IOException
import java.io.InterruptedIOException

/** Keep a progressive extractor's logical read open across adjacent HTTP responses. */
@UnstableApi
internal class VodRangeDataSource(
    private val http: HttpDataSource,
    private val initialBytes: Long,
    private val requestBytes: Long,
) : DataSource by http {
    private lateinit var spec: DataSpec
    private lateinit var window: VodRangeWindow

    override fun open(dataSpec: DataSpec): Long {
        // Limit the request on the wire only. A bounded DataSpec would make
        // DefaultHttpDataSource stop partway through a 200 response, downloading
        // and skipping the same prefix again for every subsequent segment.
        spec = dataSpec.buildUpon().setPosition(0).setLength(C.LENGTH_UNSET.toLong()).build()
        window = VodRangeWindow(dataSpec.position, dataSpec.length)
        openSegment(initialBytes)
        // A short HTTP response must not become the extractor's file size.
        return window.remaining
    }

    private fun openSegment(limit: Long) {
        val length = window.nextLength(limit)
        val range = checkNotNull(HttpUtil.buildRangeRequestHeader(window.position, length))
        try {
            http.open(spec.withAdditionalHeaders(mapOf("Range" to range)))
        } catch (error: HttpDataSource.InvalidResponseCodeException) {
            // The transport sees position zero. Check EOF against the actual
            // offset when a preceding 206 omitted the complete document size.
            if (error.responseCode != 416) throw error
            val contentRange = error.headerFields["Content-Range"]?.firstOrNull()
            window.accept(length, 416, contentRange, null)
            return
        }
        val headers = http.responseHeaders
        val skip = window.accept(
            length, http.responseCode,
            headers["Content-Range"]?.firstOrNull(),
            headers["Content-Length"]?.firstOrNull()?.toLongOrNull(),
        )
        if (skip > 0) skipPrefix(skip)
    }

    private fun skipPrefix(length: Long) {
        val scratch = ByteArray(16 * 1024)
        var left = length
        while (left > 0) {
            if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
            val n = http.read(scratch, 0, minOf(left, scratch.size.toLong()).toInt())
            if (n <= 0) throw EOFException("Incomplete HTTP prefix")
            left -= n
        }
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (window.remaining == 0L) return C.RESULT_END_OF_INPUT
        if (window.segmentRemaining == 0L) {
            http.close()
            openSegment(requestBytes)
            if (window.remaining == 0L) return C.RESULT_END_OF_INPUT
        }
        val count = http.read(buffer, offset, minOf(length.toLong(), window.segmentRemaining).toInt())
        window.advance(count)
        return count
    }
}

/** One per track and per extractor open (including seeks). A negative length is unknown. */
internal class VodRangeWindow(start: Long, length: Long) {
    var position = start
        private set
    var remaining = length
        private set
    var segmentRemaining = 0L
        private set
    private var total: Long? = null
    private var allowUnknownEnd = false

    fun nextLength(limit: Long) = if (remaining < 0) limit else minOf(limit, remaining)

    /** Returns the prefix to discard once if the server ignored the requested offset. */
    fun accept(requested: Long, status: Int, range: String?, contentLength: Long?): Long {
        val size: Long?
        allowUnknownEnd = status == 200 && contentLength == null && remaining < 0
        when (status) {
            206 -> {
                val fields = range?.let { contentRange.matchEntire(it) }?.groupValues
                    ?: throw IOException("Missing HTTP content range")
                val start = fields[1].toLongOrNull()
                val last = fields[2].toLongOrNull()
                size = if (fields[3] == "*") null else fields[3].toLongOrNull()
                    ?: throw IOException("Invalid HTTP resource length")
                if (start != position || last == null || last < position ||
                    last - position >= requested || (size != null && last >= size)) {
                    throw IOException("Invalid HTTP content range")
                }
                segmentRemaining = last - position + 1
                if (contentLength != null && contentLength != segmentRemaining) {
                    throw IOException("Inconsistent HTTP range length")
                }
            }
            200 -> {
                size = contentLength
                segmentRemaining = nextLength(Long.MAX_VALUE)
            }
            // A 416 is accepted only at the exact end of the file.
            416 -> {
                if (!"bytes */$position".equals(range, ignoreCase = true)) {
                    throw IOException("HTTP range outside the resource")
                }
                size = position
                segmentRemaining = 0
            }
            else -> throw IOException("Unexpected HTTP status $status")
        }
        if (size != null) {
            if (size < position || (total != null && total != size)) {
                throw IOException("HTTP resource length changed")
            }
            total = size
            remaining = nextLength(size - position)
            segmentRemaining = minOf(segmentRemaining, remaining)
        }
        return if (status == 200) position else 0
    }

    fun advance(count: Int) {
        if (count < 0) {
            if (!allowUnknownEnd) throw EOFException("Incomplete HTTP range")
            remaining = 0
            return
        }
        position += count
        segmentRemaining -= count
        if (remaining >= 0) remaining -= count
    }

    private companion object {
        val contentRange = Regex("""bytes (\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE)
    }
}
