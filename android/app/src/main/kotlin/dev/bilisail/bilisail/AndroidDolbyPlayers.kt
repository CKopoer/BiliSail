package dev.bilisail.bilisail

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.audiofx.LoudnessEnhancer
import android.net.Uri
import android.os.Build
import android.view.Display
import androidx.annotation.RequiresApi
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.alexmercerind.media_kit_video.VideoFrameCapture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.pow
import kotlin.math.roundToInt

// Only this fixed vocabulary crosses the channel. A Media3 error can include
// signed URLs, request headers and response bodies in its message and cause.
@UnstableApi
internal fun dolbyFailureKind(errorCode: Int, httpStatus: Int?): String = when (errorCode) {
    PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS ->
        if (httpStatus == 403 || httpStatus == 410) "networkRejected" else "networkRead"
    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "networkRead"
    PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED,
    PlaybackException.ERROR_CODE_AUDIO_TRACK_WRITE_FAILED,
    PlaybackException.ERROR_CODE_AUDIO_TRACK_OFFLOAD_INIT_FAILED,
    PlaybackException.ERROR_CODE_AUDIO_TRACK_OFFLOAD_WRITE_FAILED -> "audioOutput"
    else -> "nativePlayback"
}

// Android 14 added PQ/HLG tone mapping to HWUI's Surface readback. Dolby
// Vision can still need vendor display processing after the decoder surface.
@UnstableApi
internal fun supportsFrameExport(
    sdk: Int, mime: String?, transfer: Int?, hdrHint: Boolean, hasDrm: Boolean,
): Boolean {
    if (hasDrm || mime == null || mime == MimeTypes.VIDEO_DOLBY_VISION) return false
    return when (transfer) {
        C.COLOR_TRANSFER_ST2084, C.COLOR_TRANSFER_HLG -> sdk >= 34
        C.COLOR_TRANSFER_SDR, C.COLOR_TRANSFER_SRGB, C.COLOR_TRANSFER_GAMMA_2_2 -> true
        null, Format.NO_VALUE -> !hdrHint
        else -> false
    }
}

private val VideoSize.displayWidth: Int
    get() = if (pixelWidthHeightRatio.isFinite()) (width * pixelWidthHeightRatio).roundToInt() else 0

/** A single platform player owns both tracks. No independently running audio player. */
@UnstableApi
@RequiresApi(29)
internal class AndroidDolbyPlayers(
    private val context: Context, messenger: BinaryMessenger,
    private val createOutput: (Int, Int) -> HdrVideoSurfaces.Output,
    private val releaseOutput: (Long) -> Unit,
    private val supportsVideoHdr: () -> IntArray,
) {
    private val channel = MethodChannel(messenger, "bilisail/dolby_player")
    private val sessions = mutableMapOf<Long, Session>()
    private val codecs by lazy {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.argument<Number>("id")?.toLong()
            if (id == null) {
                result.error("argument", "Missing player ID", null)
                return@setMethodCallHandler
            }
            try {
                val session = sessions[id]
                when (call.method) {
                    "open" -> {
                        if (session != null) { result.error("duplicate", "Player exists", null); return@setMethodCallHandler }
                        val buffer = requireNotNull(call.argument<Number>("bufferMs")).toLong()
                            .coerceIn(1, Int.MAX_VALUE.toLong()).toInt()
                        val loadControl = DefaultLoadControl.Builder().setBufferDurationsMs(
                            buffer, buffer, minOf(buffer, 1000), minOf(buffer, 2000)).build()
                        val allowDolbyVideo = call.argument<Boolean>("allowDolbyVideo") == true
                        val renderers = DolbyRenderers(context)
                        val player = Session(
                            ExoPlayer.Builder(context, renderers).setLoadControl(loadControl).build(),
                            renderers, allowDolbyVideo, call.argument<Boolean>("hdr") == true,
                            call.argument<Boolean>("directHdr") == true,
                        )
                        sessions[id] = player
                        val source = requireNotNull(call.argument<String>("media"))
                        val audio = call.argument<String>("audio")
                        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                        val http = DefaultHttpDataSource.Factory().setDefaultRequestProperties(headers)
                        val initial = call.argument<Number>("initialRequestBytes")?.toLong()
                        val steady = call.argument<Number>("requestBytes")?.toLong()
                        val network = if (initial != null && steady != null) {
                            DataSource.Factory { VodRangeDataSource(http.createDataSource(), initial, steady) }
                        } else http
                        val factory = ProgressiveMediaSource.Factory(DefaultDataSource.Factory(context, network), dolbyExtractors())
                        fun track(url: String) = factory.createMediaSource(MediaItem.fromUri(Uri.parse(url)))
                        val media = track(source)
                        player.exo.setMediaSource(if (audio == null) media else MergingMediaSource(media, track(audio)),
                            call.argument<Number>("position")?.toLong() ?: 0)
                        player.volume = (call.argument<Number>("volume")?.toFloat() ?: 100f) / 100f
                        player.applyVolume()
                        player.exo.prepare()
                        result.success(null)
                    }
                    "release" -> { sessions.remove(id)?.close(); result.success(null) }
                    "state" -> result.success(session?.state())
                    "capture" -> if (session == null) result.success(null) else session.capture(result)
                    else -> {
                        if (session == null) { result.error("closed", "Player closed", null); return@setMethodCallHandler }
                        when (call.method) {
                            "play" -> session.exo.play()
                            "pause" -> session.exo.pause()
                            "rate" -> session.exo.setPlaybackSpeed(requireNotNull(call.argument<Number>("value")).toFloat())
                            "volume" -> {
                                session.volume = requireNotNull(call.argument<Number>("value")).toFloat()
                                session.applyVolume()
                            }
                            "gain" -> {
                                session.gain = requireNotNull(call.argument<Number>("value")).toDouble()
                                session.applyVolume()
                            }
                            "seek" -> session.exo.seekTo(requireNotNull(call.argument<Number>("value")).toLong())
                            else -> { result.notImplemented(); return@setMethodCallHandler }
                        }
                        result.success(null)
                    }
                }
            } catch (error: RuntimeException) {
                if (call.method == "open") sessions.remove(id)?.close()
                result.error("dolby_playback", error.javaClass.simpleName, null)
            }
        }
    }

    // Media3 can select a compatible HEVC base layer for Profile 8. Record the
    // MIME actually used to configure the decoder before admitting Dolby output.
    private class DolbyRenderers(context: Context) : DefaultRenderersFactory(context) {
        @Volatile var hardwareDolbyDecoder: String? = null
            private set
        override fun getCodecAdapterFactory(): MediaCodecAdapter.Factory {
            val delegate = super.getCodecAdapterFactory()
            return MediaCodecAdapter.Factory { config ->
                val adapter = delegate.createAdapter(config)
                if (MimeTypes.isVideo(config.format.sampleMimeType)) {
                    val codec = config.codecInfo
                    // Media3 resolves vendor Dolby MIME aliases in codecMimeType.
                    val dolby = codec.hardwareAccelerated && codec.mimeType == MimeTypes.VIDEO_DOLBY_VISION &&
                        config.mediaFormat.getString(MediaFormat.KEY_MIME) == codec.codecMimeType
                    hardwareDolbyDecoder = if (dolby) codec.name else null
                }
                adapter
            }
        }
    }

    private inner class Session(val exo: ExoPlayer, val renderers: DolbyRenderers,
        val allowDolbyVideo: Boolean, val hdrHint: Boolean,
        val directHdr: Boolean) : Player.Listener, AnalyticsListener {
        private var output: HdrVideoSurfaces.Output? = null
        private var audioDecoder: String? = null
        private var videoDecoder: String? = null
        private var encoding: Int? = null
        private var channels: Int? = null
        private var sampleRate: Int? = null
        private var rendered = false
        private var rejected = false
        var volume = 1f
        var gain = 0.0
        private var gainEffect: LoudnessEnhancer? = null

        fun applyVolume() {
            val amplitude = volume * 10.0.pow(gain / 20)
            exo.volume = amplitude.coerceIn(0.0, 1.0).toFloat()
            if (amplitude > 1 && exo.audioSessionId != C.AUDIO_SESSION_ID_UNSET) {
                val effect = gainEffect ?: LoudnessEnhancer(exo.audioSessionId).also { gainEffect = it }
                effect.setTargetGain((2000 * kotlin.math.log10(amplitude)).roundToInt())
                effect.enabled = true
            } else {
                gainEffect?.release()
                gainEffect = null
            }
        }

        init { exo.addListener(this); exo.addAnalyticsListener(this) }

        override fun onTracksChanged(tracks: Tracks) {
            if (tracks.groups.isEmpty()) return
            val formats = tracks.groups.flatMap { group ->
                (0 until group.length).filter(group::isTrackSelected).map(group::getTrackFormat)
            }
            val video = formats.firstOrNull { MimeTypes.isVideo(it.sampleMimeType) }
            val hasJoc = formats.any { it.sampleMimeType == MimeTypes.AUDIO_E_AC3_JOC }
            val dolby = video?.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION
            val hasDolbyVideoAndAudio = allowDolbyVideo && dolby && formats.any { MimeTypes.isAudio(it.sampleMimeType) }
            if (directHdr) {
                if (Build.VERSION.SDK_INT < 34 || !hdrHint ||
                    video?.sampleMimeType != MimeTypes.VIDEO_H265 ||
                    video.colorInfo?.colorSpace != C.COLOR_SPACE_BT2020 ||
                    video.colorInfo?.colorTransfer !in listOf(C.COLOR_TRANSFER_ST2084, C.COLOR_TRANSFER_HLG) ||
                    formats.none { it.sampleMimeType == MimeTypes.AUDIO_AAC }) {
                    rejected = true
                    return
                }
            } else if (!hasJoc && !hasDolbyVideoAndAudio) { rejected = true; return }
            if (video == null) {
                // A selected JOC track does not excuse dropping video.
                if (tracks.groups.any { it.type == C.TRACK_TYPE_VIDEO }) rejected = true
                return
            }
            val displays = supportsVideoHdr()
            val hdrType = when {
                dolby -> Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION
                video.colorInfo?.colorTransfer == C.COLOR_TRANSFER_ST2084 -> Display.HdrCapabilities.HDR_TYPE_HDR10
                video.colorInfo?.colorTransfer == C.COLOR_TRANSFER_HLG -> Display.HdrCapabilities.HDR_TYPE_HLG
                else -> null
            }
            if ((hdrType != null && hdrType !in displays) ||
                video.width !in 1..16384 || video.height !in 1..16384) { rejected = true; return }
            if (output == null) {
                try {
                    output = createOutput(video.width, video.height)
                    exo.setVideoSurface(output?.surface)
                } catch (_: RuntimeException) { rejected = true }
            }
        }

        override fun onRenderedFirstFrame() { rendered = true }
        override fun onAudioDecoderInitialized(eventTime: AnalyticsListener.EventTime, decoderName: String,
            initializedTimestampMs: Long, initializationDurationMs: Long) { audioDecoder = decoderName }
        override fun onVideoDecoderInitialized(eventTime: AnalyticsListener.EventTime, decoderName: String,
            initializedTimestampMs: Long, initializationDurationMs: Long) { videoDecoder = decoderName }
        override fun onAudioTrackInitialized(eventTime: AnalyticsListener.EventTime, audioTrackConfig: AudioSink.AudioTrackConfig) {
            encoding = audioTrackConfig.encoding
            channels = Integer.bitCount(audioTrackConfig.channelConfig)
            sampleRate = audioTrackConfig.sampleRate
        }

        private fun canExportFrame(): Boolean {
            val video = exo.videoFormat ?: return false
            val size = exo.videoSize
            return rendered && !rejected && exo.playerError == null && output?.surface?.isValid == true &&
                VideoFrameCapture.supportsSize(size.displayWidth, size.height) &&
                supportsFrameExport(Build.VERSION.SDK_INT, video.sampleMimeType, video.colorInfo?.colorTransfer,
                    hdrHint || video.colorInfo?.hdrStaticInfo != null,
                    video.drmInitData != null || video.cryptoType != C.CRYPTO_TYPE_NONE)
        }

        fun capture(result: MethodChannel.Result) {
            if (!canExportFrame()) { result.success(null); return }
            val size = exo.videoSize
            VideoFrameCapture.capture(output?.surface, size.displayWidth, size.height, result)
        }

        fun state(): Map<String, Any?> {
            val video = exo.videoFormat
            val dolby = video?.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION
            val verifiedVideo = dolby && videoDecoder != null && videoDecoder == renderers.hardwareDolbyDecoder
            val verifiedHdr = directHdr && videoDecoder != null && codecs.any {
                it.name == videoDecoder && it.isHardwareAccelerated && MimeTypes.VIDEO_H265 in it.supportedTypes
            }
            if (directHdr && videoDecoder != null && !verifiedHdr) rejected = true
            if (dolby && videoDecoder != null && !verifiedVideo) rejected = true
            val audio = exo.audioFormat
            val error = exo.playerError
            val failure = error?.let {
                val status = generateSequence(it.cause) { cause -> cause.cause }
                    .take(8).filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
                    .firstOrNull()?.responseCode
                dolbyFailureKind(it.errorCode, status)
            }
            val jocDecoder = audioDecoder?.let { decoder ->
                codecs.any { it.name == decoder && MimeTypes.AUDIO_E_AC3_JOC in it.supportedTypes }
            } == true
            return mapOf(
                "failed" to (rejected || error != null),
                "failureKind" to failure,
                "ready" to (exo.playbackState == Player.STATE_READY),
                "buffering" to (exo.playbackState == Player.STATE_BUFFERING),
                "ended" to (exo.playbackState == Player.STATE_ENDED),
                "position" to exo.currentPosition, "duration" to exo.duration.coerceAtLeast(0),
                "buffered" to exo.bufferedPosition, "surface" to output?.reference,
                "frame" to rendered, "width" to exo.videoSize.width, "height" to exo.videoSize.height,
                "canExportFrame" to canExportFrame(),
                "video" to video?.sampleMimeType, "videoDecoder" to videoDecoder,
                // A JOC candidate can also have a verified Dolby video decoder
                // even when video alone could not initiate a platform probe.
                "hardwareDolbyVideo" to verifiedVideo,
                "hardwareHdrVideo" to verifiedHdr,
                "hdrTransfer" to if (!verifiedHdr) null else when (video?.colorInfo?.colorTransfer) {
                    C.COLOR_TRANSFER_ST2084 -> "pq"
                    C.COLOR_TRANSFER_HLG -> "hlg"
                    else -> null
                },
                "videoDrops" to exo.videoDecoderCounters?.run { ensureUpdated(); droppedBufferCount },
                "audio" to audio?.sampleMimeType, "audioDecoder" to audioDecoder, "gain" to gain,
                "dolbyRenderer" to (jocDecoder || encoding == AudioFormat.ENCODING_E_AC3_JOC ||
                    encoding == AudioFormat.ENCODING_E_AC3),
                "channels" to channels, "sampleRate" to sampleRate,
                "output" to when (encoding) {
                    AudioFormat.ENCODING_E_AC3_JOC -> "E-AC-3 JOC"
                    AudioFormat.ENCODING_E_AC3 -> "E-AC-3"
                    AudioFormat.ENCODING_PCM_16BIT -> "PCM 16-bit"
                    AudioFormat.ENCODING_PCM_FLOAT -> "PCM float"
                    null -> null
                    else -> "Android AudioTrack encoding ${encoding}"
                }
            )
        }
        fun close() {
            gainEffect?.release()
            try { exo.release() } finally { output?.let { releaseOutput(it.reference) }; output = null }
        }
    }

    fun releaseSessions() {
        sessions.values.forEach { it.close() }
        sessions.clear()
    }

    fun close() {
        channel.setMethodCallHandler(null)
        releaseSessions()
    }
}
