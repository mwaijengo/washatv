package com.washatv.player

import android.content.Context
import android.os.Handler
import android.util.Log
import com.washatv.safeUrlForLogs
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.HttpMediaDrmCallback
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.hls.playlist.DefaultHlsPlaylistTracker
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import com.washatv.domain.model.DrmType
import com.washatv.domain.model.StreamSession
import org.json.JSONArray
import org.json.JSONObject
import java.util.ArrayList

/**
 * Orizon TV 1.7.1 player factory (`mi1` / DirectPlay).
 * Builds ExoPlayer + DASH/HLS/progressive sources over OkHttp, with Widevine/ClearKey.
 */
@OptIn(UnstableApi::class)
class OrizonPlayerFactory(private val context: Context) {

    fun createPlayer(
        preferredAudioLanguage: String = "sw",
        preferences: PlaybackPreferences = PlaybackPreferences.current(),
    ): ExoPlayer {
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                MIN_BUFFER_MS,
                MAX_BUFFER_MS,
                BUFFER_FOR_PLAYBACK_MS,
                BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS,
            )
            .setPrioritizeTimeOverSizeThresholds(true)
            .setBackBuffer(BACK_BUFFER_MS, false)
            .build()

        val maxVideoHeight = preferences.maxVideoHeight()
        val audioLang = preferredAudioLanguage.ifBlank { "sw" }.lowercase()
        // Prefer requested lang, then common Azam/Swahili/English tags so we never end up
        // with video-only when the preferred code does not match the MPD exactly.
        val audioPrefs = when {
            audioLang == "sw" || audioLang.startsWith("sw") ->
                arrayOf("sw", "swa", "en", "eng")
            audioLang == "en" || audioLang.startsWith("en") ->
                arrayOf("en", "eng", "sw", "swa")
            else -> arrayOf(audioLang, "sw", "swa", "en", "eng")
        }
        val trackSelector = DefaultTrackSelector(context)
        trackSelector.parameters = trackSelector.buildUponParameters()
            .setPreferredAudioLanguages(*audioPrefs)
            .setMaxVideoSize(Int.MAX_VALUE, maxVideoHeight)
            .setForceHighestSupportedBitrate(false)
            .setTunnelingEnabled(false)
            .build()

        val renderersFactory = object : DefaultRenderersFactory(context) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                val base = DefaultAudioSink.Builder(context)
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(false)
                    .setAudioTrackBufferSizeProvider(SteadyAudioBuffer)
                    .build()
                return DiscontinuityTolerantAudioSink(base)
            }

            override fun buildVideoRenderers(
                context: Context,
                extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector,
                enableDecoderFallback: Boolean,
                eventHandler: Handler,
                eventListener: VideoRendererEventListener,
                allowedVideoJoiningTimeMs: Long,
                out: ArrayList<Renderer>,
            ) {
                out.add(
                    object : MediaCodecVideoRenderer(
                        context,
                        mediaCodecSelector,
                        allowedVideoJoiningTimeMs,
                        enableDecoderFallback,
                        eventHandler,
                        eventListener,
                        MAX_DROPPED_VIDEO_FRAMES_TO_NOTIFY,
                    ) {
                        override fun shouldDropBuffersToKeyframe(
                            earlyUs: Long,
                            elapsedRealtimeUs: Long,
                            isLastBuffer: Boolean,
                        ): Boolean = false

                        override fun shouldDropOutputBuffer(
                            earlyUs: Long,
                            elapsedRealtimeUs: Long,
                            isLastBuffer: Boolean,
                        ): Boolean {
                            if (earlyUs > -LATE_FRAME_GRACE_US) return false
                            return super.shouldDropOutputBuffer(earlyUs, elapsedRealtimeUs, isLastBuffer)
                        }
                    },
                )
            }
        }.apply {
            setEnableDecoderFallback(true)
            setEnableAudioTrackPlaybackParams(false)
            setAllowedVideoJoiningTimeMs(VIDEO_JOIN_MS)
            setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        }

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        return ExoPlayer.Builder(context)
            .setRenderersFactory(renderersFactory)
            .setTrackSelector(trackSelector)
            .setLoadControl(loadControl)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus= */ true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .setHandleAudioBecomingNoisy(true)
            // Switching the display refresh rate mid-stream makes the picture hitch.
            .setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .build()
            .apply {
                videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT
                repeatMode = Player.REPEAT_MODE_OFF
                volume = 1f
                playWhenReady = true
            }
    }

    fun play(player: ExoPlayer, session: StreamSession, formatOverride: Format? = null) {
        val url = session.mpdUrl.trim()
        require(url.isNotEmpty()) { "URL cannot be empty" }
        val format = formatOverride ?: classify(url)
        if (format == Format.GATEWAY) {
            throw IllegalArgumentException("Gateway URL must use WebView")
        }
        val keyCount = session.drmData.keys?.size ?: 0
        Log.i(TAG, "drm=${session.drmType} keys=$keyCount format=$format url=${safeUrlForLogs(url)}")
        applyPlaybackQuality(player, session)
        if (format == Format.HLS) {
            HlsPlaylistStitcher.reset()
        }
        val mediaHeaders = buildMediaHeaders(session)
        val licenseHeaders = buildLicenseHeaders(session)
        val dataSource = OrizonStreamClient.dataSourceFactory(mediaHeaders)
        val mediaItem = buildMediaItem(session, format, licenseHeaders)
        val factory = mediaSourceFactory(format, dataSource)
        if (session.drmType != DrmType.NONE) {
            try {
                val drm = createDrmSessionManager(session, licenseHeaders)
                factory.setDrmSessionManagerProvider { drm }
            } catch (e: Exception) {
                if (format != Format.HLS) throw e
                Log.w(TAG, "DRM manager skipped for HLS: ${e.message}")
            }
        }
        player.setMediaSource(factory.createMediaSource(mediaItem))
        player.prepare()
        player.playWhenReady = true
    }

    fun classify(url: String): Format {
        val trimmed = url.trim()
        val noQuery = trimmed.substringBefore('?').substringBefore('#')
        if (noQuery.endsWith("stream.php", ignoreCase = true)) return Format.HLS
        if (noQuery.endsWith("manifest.php", ignoreCase = true)) return Format.DASH
        if (noQuery.endsWith(".mpd", ignoreCase = true)) return Format.DASH
        if (noQuery.endsWith(".m3u8", ignoreCase = true) ||
            noQuery.endsWith(".m3u", ignoreCase = true)
        ) {
            return Format.HLS
        }
        if (noQuery.endsWith(".mp4", ignoreCase = true) ||
            noQuery.endsWith(".m4v", ignoreCase = true) ||
            noQuery.endsWith(".webm", ignoreCase = true) ||
            noQuery.endsWith(".mkv", ignoreCase = true) ||
            noQuery.endsWith(".ts", ignoreCase = true)
        ) {
            return Format.PROGRESSIVE
        }
        return when (StreamUrlClassifier.detectFormat(trimmed)) {
            StreamUrlClassifier.Format.DASH -> Format.DASH
            StreamUrlClassifier.Format.HLS -> {
                // IPTV-style URLs without .m3u8 often serve raw TS — HLS parser fails with EXTM3U.
                if (StreamUrlClassifier.isLikelyIptvLiveUrl(trimmed) &&
                    !trimmed.contains(".m3u8", ignoreCase = true) &&
                    !trimmed.contains(".m3u", ignoreCase = true)
                ) {
                    Format.PROGRESSIVE
                } else {
                    Format.HLS
                }
            }
            StreamUrlClassifier.Format.PROGRESSIVE -> Format.PROGRESSIVE
            StreamUrlClassifier.Format.GATEWAY -> Format.GATEWAY
            StreamUrlClassifier.Format.UNKNOWN -> Format.PROGRESSIVE
        }
    }

    enum class Format { DASH, HLS, PROGRESSIVE, GATEWAY }

    /**
     * Extension is the format. A `.m3u8` body is `#EXTM3U`, so a later DASH or
     * progressive attempt parses it as XML or a media file and stops playback.
     */
    fun lockedFormat(url: String): Format? {
        val path = url.trim().substringBefore('?').substringBefore('#')
        return when {
            path.endsWith("stream.php", ignoreCase = true) ||
                path.endsWith(".m3u8", ignoreCase = true) ||
                path.endsWith(".m3u", ignoreCase = true) -> Format.HLS
            path.endsWith("manifest.php", ignoreCase = true) ||
                path.endsWith(".mpd", ignoreCase = true) -> Format.DASH
            path.endsWith(".mp4", ignoreCase = true) ||
                path.endsWith(".m4v", ignoreCase = true) ||
                path.endsWith(".webm", ignoreCase = true) ||
                path.endsWith(".mkv", ignoreCase = true) ||
                path.endsWith(".ts", ignoreCase = true) -> Format.PROGRESSIVE
            else -> null
        }
    }

    /** Live bridges often publish a new media sequence. That is a restart, not a broken stream. */
    fun isHlsPlaylistReset(error: Throwable): Boolean {
        return generateSequence(error) { it.cause }
            .any { it.javaClass.name.contains("PlaylistResetException") }
    }

    private fun mediaSourceFactory(
        format: Format,
        dataSource: HttpDataSource.Factory,
    ): androidx.media3.exoplayer.source.MediaSource.Factory {
        val retries = DefaultLoadErrorHandlingPolicy(LOAD_ERROR_RETRY_COUNT)
        return when (format) {
            Format.DASH -> DashMediaSource.Factory(dataSource)
                .setFallbackTargetLiveOffsetMs(DASH_LIVE_TARGET_OFFSET_MS)
                .setLoadErrorHandlingPolicy(retries)
            Format.HLS -> HlsMediaSource.Factory(dataSource)
                .setAllowChunklessPreparation(true)
                .setLoadErrorHandlingPolicy(retries)
                // Live bridges publish in bursts. The default (3.5 target durations without a new
                // segment) throws PlaylistStuckException and the player restarts with a loading spinner.
                .setPlaylistTrackerFactory { dataSourceFactory, policy, parserFactory ->
                    DefaultHlsPlaylistTracker(
                        dataSourceFactory,
                        policy,
                        parserFactory,
                        PLAYLIST_STUCK_TARGET_DURATION_COEFFICIENT,
                    )
                }
            Format.PROGRESSIVE -> ProgressiveMediaSource.Factory(dataSource)
                .setLoadErrorHandlingPolicy(retries)
            Format.GATEWAY -> throw IllegalArgumentException("Gateway URL must use WebView")
        }
    }

    private fun buildMediaItem(
        session: StreamSession,
        format: Format,
        headers: Map<String, String>,
    ): MediaItem {
        val builder = MediaItem.Builder()
            .setUri(session.mpdUrl)
            .setMimeType(
                when (format) {
                    Format.HLS -> "application/x-mpegurl"
                    Format.DASH -> "application/dash+xml"
                    Format.PROGRESSIVE, Format.GATEWAY -> null
                },
            )
        if (format == Format.HLS || format == Format.DASH) {
            // Sit inside the live window and lock 1x. Speeding up to catch the
            // edge is what scratches the sound and pauses the picture.
            val target = if (format == Format.HLS) HLS_LIVE_TARGET_OFFSET_MS else DASH_LIVE_TARGET_OFFSET_MS
            val min = if (format == Format.HLS) HLS_LIVE_MIN_OFFSET_MS else DASH_LIVE_MIN_OFFSET_MS
            val max = if (format == Format.HLS) HLS_LIVE_MAX_OFFSET_MS else DASH_LIVE_MAX_OFFSET_MS
            builder.setLiveConfiguration(
                MediaItem.LiveConfiguration.Builder()
                    .setTargetOffsetMs(target)
                    .setMinOffsetMs(min)
                    .setMaxOffsetMs(max)
                    .setMinPlaybackSpeed(1f)
                    .setMaxPlaybackSpeed(1f)
                    .build(),
            )
        }
        if (session.drmType != DrmType.NONE) {
            builder.setDrmConfiguration(buildDrmConfiguration(session, headers))
        }
        return builder.build()
    }

    private fun buildDrmConfiguration(
        session: StreamSession,
        headers: Map<String, String>,
    ): MediaItem.DrmConfiguration {
        return when (session.drmType) {
            DrmType.WIDEVINE, DrmType.WIDEVINE_L1, DrmType.WIDEVINE_L3 ->
                MediaItem.DrmConfiguration.Builder(C.WIDEVINE_UUID)
                    .setLicenseUri(session.licenseUrl.takeIf { it.isNotBlank() })
                    .setLicenseRequestHeaders(headers)
                    // Multi-session: DASH often uses separate keys for audio/video.
                    .setMultiSession(true)
                    .build()
            DrmType.PLAYREADY ->
                MediaItem.DrmConfiguration.Builder(C.PLAYREADY_UUID)
                    .setLicenseUri(session.licenseUrl.takeIf { it.isNotBlank() })
                    .setLicenseRequestHeaders(headers)
                    .setMultiSession(true)
                    .build()
            DrmType.CLEARKEY ->
                MediaItem.DrmConfiguration.Builder(C.CLEARKEY_UUID)
                    .setMultiSession(true)
                    .build()
            DrmType.NONE ->
                MediaItem.DrmConfiguration.Builder(C.WIDEVINE_UUID).build()
        }
    }

    private fun createDrmSessionManager(
        session: StreamSession,
        headers: Map<String, String>,
    ): DefaultDrmSessionManager {
        return when (session.drmType) {
            DrmType.WIDEVINE, DrmType.WIDEVINE_L1, DrmType.WIDEVINE_L3 ->
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.WIDEVINE_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setMultiSession(true)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(
                        HttpMediaDrmCallback(
                            session.licenseUrl,
                            OrizonStreamClient.dataSourceFactory(headers),
                        ),
                    )
            DrmType.PLAYREADY ->
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.PLAYREADY_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setMultiSession(true)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(
                        HttpMediaDrmCallback(
                            session.licenseUrl,
                            OrizonStreamClient.dataSourceFactory(headers),
                        ),
                    )
            DrmType.CLEARKEY ->
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.CLEARKEY_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setMultiSession(true)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(LocalMediaDrmCallback(buildClearKeyJson(session)))
            DrmType.NONE ->
                throw IllegalArgumentException("No DRM")
        }
    }

    private fun buildClearKeyJson(session: StreamSession): ByteArray {
        val keys = session.drmData.keys
        if (keys.isNullOrEmpty()) {
            throw IllegalArgumentException("Invalid clearkey format. Expected: kid:key")
        }
        val keysArray = JSONArray()
        for (clearKey in keys) {
            keysArray.put(
                JSONObject()
                    .put("kty", "oct")
                    .put("kid", clearKey.kid)
                    .put("k", clearKey.k),
            )
        }
        return JSONObject()
            .put("keys", keysArray)
            .put("type", "temporary")
            .toString()
            .toByteArray(Charsets.UTF_8)
    }

    private fun applyPlaybackQuality(player: ExoPlayer, session: StreamSession) {
        val selector = player.trackSelector as? DefaultTrackSelector ?: return
        val prefs = PlaybackPreferences.current()
        val drmCap = when (session.drmType) {
            // Widevine secure decode often stays black above 480p. ClearKey is safe at 720p.
            DrmType.WIDEVINE, DrmType.WIDEVINE_L1, DrmType.WIDEVINE_L3 -> 480
            DrmType.CLEARKEY -> 720
            else -> Int.MAX_VALUE
        }
        val cap = minOf(prefs.maxVideoHeight(), drmCap)
        val pinned = prefs.pinsQuality()
        val selection = selector.parameters
            .buildUpon()
            .setMaxVideoSize(Int.MAX_VALUE, cap)
            .setExceedVideoConstraintsIfNecessary(true)
            .setAllowVideoNonSeamlessAdaptiveness(false)
            // One size for the whole program. Climbing 360 → 720 is the hitch.
            .setForceHighestSupportedBitrate(true)
        if (pinned && cap < Int.MAX_VALUE) {
            selection.setMinVideoSize(0, cap)
        } else {
            selection.setMinVideoSize(0, 0)
        }
        selector.parameters = selection.build()
        Log.i(TAG, "quality cap=$cap pinned=$pinned choice=${prefs.defaultQuality}")
    }

    /** Playlist and segment GETs. Never includes license-only `nv-authorizations`. */
    private fun buildMediaHeaders(session: StreamSession): Map<String, String> {
        val sessionHeaders = LinkedHashMap<String, String>()
        session.headers.forEach { (key, value) ->
            if (!key.equals("nv-authorizations", ignoreCase = true)) {
                sessionHeaders[key] = value
            }
        }
        val headers = PlaybackHttpHeaders.merge(sessionHeaders, session.mpdUrl)
        if (!PlaybackHttpHeaders.isApiPlayUrl(session.mpdUrl) &&
            session.token.isNotEmpty() &&
            headers.keys.none { it.equals("Authorization", ignoreCase = true) }
        ) {
            headers["Authorization"] = "Bearer ${session.token}"
        }
        Log.i(TAG, "request headers keys=${headers.keys.sorted()}")
        return headers
    }

    /** Widevine license POST only. The media CDN must not see this header. */
    private fun buildLicenseHeaders(session: StreamSession): Map<String, String> {
        val value = (session.drmData.headers.orEmpty() + session.headers).entries
            .firstOrNull { it.key.equals("nv-authorizations", ignoreCase = true) }
            ?.value
            ?.trim()
            .orEmpty()
        if (value.isEmpty()) return emptyMap()
        return mapOf("nv-authorizations" to value)
    }

    companion object {
        private const val TAG = "OrizonPlayerFactory"
        private const val MIN_BUFFER_MS = 20_000
        private const val MAX_BUFFER_MS = 50_000
        // First picture after a short cushion. The 20s minimum keeps filling after that.
        private const val BUFFER_FOR_PLAYBACK_MS = 2_500
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 6_500
        private const val BACK_BUFFER_MS = 0
        // Sit well behind the live edge so a late playlist or segment is absorbed by the buffer.
        private const val HLS_LIVE_TARGET_OFFSET_MS = 20_000L
        private const val HLS_LIVE_MIN_OFFSET_MS = 10_000L
        private const val HLS_LIVE_MAX_OFFSET_MS = 40_000L
        private const val PLAYLIST_STUCK_TARGET_DURATION_COEFFICIENT = 10.0
        private const val DASH_LIVE_TARGET_OFFSET_MS = 35_000L
        private const val DASH_LIVE_MIN_OFFSET_MS = 20_000L
        private const val DASH_LIVE_MAX_OFFSET_MS = 50_000L
        private const val LOAD_ERROR_RETRY_COUNT = 6
        private const val MAX_DROPPED_VIDEO_FRAMES_TO_NOTIFY = 50
        private const val VIDEO_JOIN_MS = 15_000L
        private const val LATE_FRAME_GRACE_US = 2_500_000L
    }
}

/** Keeps a short queue of audio so a device stall does not click. */
@OptIn(UnstableApi::class)
private object SteadyAudioBuffer : DefaultAudioSink.AudioTrackBufferSizeProvider {
    override fun getBufferSizeInBytes(
        minBufferSizeInBytes: Int,
        encoding: Int,
        outputMode: Int,
        pcmFrameSize: Int,
        sampleRate: Int,
        bitrate: Int,
        maxAudioTrackPlaybackSpeed: Double,
    ): Int {
        val recommended = DefaultAudioSink.AudioTrackBufferSizeProvider.DEFAULT.getBufferSizeInBytes(
            minBufferSizeInBytes,
            encoding,
            outputMode,
            pcmFrameSize,
            sampleRate,
            bitrate,
            maxAudioTrackPlaybackSpeed,
        )
        val cushion = if (pcmFrameSize > 0 && sampleRate > 0) {
            (sampleRate.toLong() * pcmFrameSize * CUSHION_MS / 1_000L)
                .coerceIn(0L, Int.MAX_VALUE.toLong())
                .toInt()
        } else {
            minBufferSizeInBytes
        }
        val chosen = maxOf(recommended, cushion, minBufferSizeInBytes)
        if (pcmFrameSize > 0 && sampleRate > 0) {
            val ms = chosen.toLong() * 1_000L / (sampleRate.toLong() * pcmFrameSize)
            Log.i("WashaAudio", "track buffer ${chosen} bytes (~${ms}ms)")
        }
        return chosen
    }

    private const val CUSHION_MS = 6_000L
}
