package com.washatv.player

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.DefaultAudioTrackBufferSizeProvider
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.HttpMediaDrmCallback
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.hls.playlist.DefaultHlsPlaylistTracker
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.ArrayList

/**
 * Texture-backed ExoPlayer. Headers go out on OkHttp (WebView cannot set
 * Referer/Origin on media requests). One steady buffer, no mid-play restart.
 */
@OptIn(UnstableApi::class)
class NativeStreamPlayer(
    private val context: Context,
    flutterEngine: FlutterEngine,
) : MethodChannel.MethodCallHandler, Player.Listener {

    private val textureRegistry: TextureRegistry = flutterEngine.renderer
    private val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD)
    private val eventChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var eventSink: EventChannel.EventSink? = null
    private var exoPlayer: ExoPlayer? = null
    private var trackSelector: DefaultTrackSelector? = null
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var surface: Surface? = null
    private var activeTextureId: Long = -1
    private var session = 0
    private var recoveries = 0
    private var hasPlayedInSession = false
    private var lastPositionMs = C.TIME_UNSET
    private var stalledTicks = 0
    private var pendingLanguage = "sw"
    private var pendingQuality = "Auto"
    private var lastHeightsKey = ""
    private var released = false
    private var currentUrl = ""
    private var currentHeaders: Map<String, String> = emptyMap()
    private var currentFormat = Format.HLS
    private var currentDrm = ""
    private var currentClearKey = ""
    private var currentLicenseUrl = ""
    private var triedRefererOnly = false
    private var triedPageHeaders = false
    private var triedExoUserAgent = false
    private var triedBareHeaders = false
    private var triedOtherFormat = false

    private val tick = object : Runnable {
        override fun run() {
            if (released) return
            val player = exoPlayer
            if (player != null &&
                hasPlayedInSession &&
                player.playWhenReady &&
                currentFormat != Format.PROGRESSIVE
            ) {
                val pos = player.currentPosition
                if (lastPositionMs != C.TIME_UNSET && pos == lastPositionMs) {
                    stalledTicks++
                    if (stalledTicks >= FROZEN_TICKS_LIMIT) {
                        stalledTicks = 0
                        if (recoveries < MAX_RECOVERIES) {
                            recoverLiveEdge(player, "position_frozen_state_${player.playbackState}")
                        } else {
                            Log.w(TAG, "frozen playback recovery exhausted")
                            emit(mapOf("type" to "error", "message" to "Stream imekwama. Inajaribu tena..."))
                            return
                        }
                    }
                } else {
                    lastPositionMs = pos
                    stalledTicks = 0
                }
            } else {
                lastPositionMs = C.TIME_UNSET
                stalledTicks = 0
            }
            emitState(force = false)
            mainHandler.postDelayed(this, TICK_INTERVAL_MS)
        }
    }

    private val stallRecovery = object : Runnable {
        override fun run() {
            if (released) return
            val player = exoPlayer ?: return
            if (player.playbackState != Player.STATE_BUFFERING || !player.playWhenReady) return
            if (currentFormat == Format.PROGRESSIVE) return
            if (recoveries >= MAX_RECOVERIES) {
                Log.w(TAG, "live stall recovery exhausted")
                emit(mapOf("type" to "error", "message" to "Stream imekwama. Inajaribu tena..."))
                return
            }
            recoverLiveEdge(player, "buffering_stall")
        }
    }

    fun attach() {
        // Warm OkHttp dispatcher and connection pool ahead of the first channel tap.
        Thread { runCatching { StreamHttpClient.okHttpClient } }.start()
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }

    fun detach() {
        released = true
        mainHandler.removeCallbacks(tick)
        mainHandler.removeCallbacks(stallRecovery)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        releasePlayer()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> {
                try {
                    val id = open(call)
                    result.success(id)
                } catch (e: Exception) {
                    Log.e(TAG, "open failed", e)
                    result.error("open_failed", e.message ?: "Imeshindwa kufungua stream", null)
                }
            }
            "play" -> {
                exoPlayer?.playWhenReady = true
                result.success(null)
            }
            "pause" -> {
                exoPlayer?.playWhenReady = false
                result.success(null)
            }
            "seek" -> {
                val seconds = call.argument<Double>("seconds") ?: 0.0
                exoPlayer?.seekTo((seconds * 1000).toLong())
                result.success(null)
            }
            "setQuality" -> {
                val quality = call.argument<String>("quality") ?: "Auto"
                pendingQuality = quality
                applyQuality(quality)
                result.success(null)
            }
            "setLanguage" -> {
                val language = call.argument<String>("language") ?: "sw"
                pendingLanguage = if (language.lowercase().startsWith("en")) "en" else "sw"
                applyLanguage(pendingLanguage)
                result.success(null)
            }
            "setMuted" -> {
                val muted = call.argument<Boolean>("muted") ?: false
                exoPlayer?.volume = if (muted) 0f else 1f
                result.success(null)
            }
            "setSpeed" -> {
                val rate = call.argument<Double>("rate") ?: 1.0
                exoPlayer?.setPlaybackSpeed(rate.toFloat().coerceIn(0.25f, 4f))
                result.success(null)
            }
            // Zoom and fit are drawn by the Flutter texture, not by the decoder.
            "setZoom", "toggleFullscreen" -> result.success(null)
            "dispose" -> {
                val textureId = (call.argument<Number>("textureId"))?.toLong()
                if (textureId == null || textureId == activeTextureId) {
                    session++
                    releasePlayer()
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun extractInlineHeaders(raw: String): Pair<String, Map<String, String>> {
        val trimmed = raw.trim()
        if (!trimmed.contains('|')) return Pair(trimmed, emptyMap())
        val parts = trimmed.split('|')
        val cleanUrl = parts[0].trim()
        val headers = LinkedHashMap<String, String>()
        for (i in 1 until parts.size) {
            val segment = parts[i].trim()
            val pairs = segment.split('&')
            for (pair in pairs) {
                val idx = pair.indexOf('=')
                if (idx > 0) {
                    val k = pair.substring(0, idx).trim()
                    val v = pair.substring(idx + 1).trim()
                    if (k.isNotEmpty() && v.isNotEmpty()) {
                        headers[k] = v
                    }
                }
            }
        }
        return Pair(cleanUrl, headers)
    }

    private fun open(call: MethodCall): Long {
        val mine = ++session
        val rawUrl = call.argument<String>("url")?.trim().orEmpty()
        if (rawUrl.isEmpty()) throw IllegalArgumentException("URL is empty")
        val (url, inlineHeaders) = extractInlineHeaders(rawUrl)
        @Suppress("UNCHECKED_CAST")
        val incoming = (call.argument<Map<String, Any?>>("headers") ?: emptyMap())
            .mapNotNull { (key, value) ->
                val text = value?.toString()?.trim().orEmpty()
                if (key.isBlank() || text.isEmpty()) null else key to text
            }
            .toMap()
        val allIncoming = LinkedHashMap<String, String>().apply {
            putAll(inlineHeaders)
            putAll(incoming)
        }
        val headers = PlaybackHttpHeaders.merge(allIncoming, url)
        val drm = call.argument<String>("drm")?.lowercase().orEmpty()
        val clearKey = call.argument<String>("clearKey").orEmpty()
        val licenseUrl = call.argument<String>("licenseUrl").orEmpty()
        pendingQuality = call.argument<String>("quality")?.takeIf { it.isNotBlank() } ?: "360p"
        pendingLanguage = if ((call.argument<String>("language") ?: "sw").lowercase().startsWith("en")) {
            "en"
        } else {
            "sw"
        }
        currentUrl = url
        currentHeaders = headers
        currentFormat = classify(url)
        currentDrm = drm
        currentClearKey = clearKey
        currentLicenseUrl = licenseUrl
        triedRefererOnly = false
        triedPageHeaders = headers.keys.any { it.equals("Referer", ignoreCase = true) }
        triedExoUserAgent = headers["User-Agent"].equals(PlaybackHttpHeaders.EXO_PLAYER_USER_AGENT, ignoreCase = true)
        triedBareHeaders = false
        triedOtherFormat = false
        Log.i(TAG, "open format=$currentFormat headerKeys=${headers.keys.sorted()}")

        releasePlayer()
        if (mine != session) return -1

        val entry = textureRegistry.createSurfaceTexture()
        val surfaceTexture = entry.surfaceTexture()
        val videoSurface = Surface(surfaceTexture)
        textureEntry = entry
        surface = videoSurface
        activeTextureId = entry.id()

        val selector = DefaultTrackSelector(
            context,
            AdaptiveTrackSelection.Factory(
                /* minDurationForQualityIncreaseMs = */ 6_000,
                /* maxDurationForQualityDecreaseMs = */ 4_000,
                /* minDurationToRetainAfterDiscardMs = */ 8_000,
                /* bandwidthFraction = */ 0.75f,
            ),
        )
        selector.parameters = selector.buildUponParameters()
            .setForceHighestSupportedBitrate(false)
            .setTunnelingEnabled(false)
            .setExceedVideoConstraintsIfNecessary(true)
            .setExceedRendererCapabilitiesIfNecessary(true)
            .setAllowVideoNonSeamlessAdaptiveness(false)
            .setMaxVideoSize(Int.MAX_VALUE, DEFAULT_MAX_HEIGHT)
            .setMaxVideoBitrate(DEFAULT_MAX_BITRATE)
            .setPreferredAudioLanguages(*audioAliases(pendingLanguage))
            .build()
        trackSelector = selector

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

        val renderers = object : DefaultRenderersFactory(context) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                val bufferSizeProvider = DefaultAudioTrackBufferSizeProvider.Builder()
                    .setMinPcmBufferDurationUs(AUDIO_MIN_BUFFER_US)
                    .setMaxPcmBufferDurationUs(AUDIO_MAX_BUFFER_US)
                    .setPcmBufferMultiplicationFactor(4)
                    .build()
                return DefaultAudioSink.Builder(context)
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(false)
                    .setAudioTrackBufferSizeProvider(bufferSizeProvider)
                    .build()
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
                        ): Boolean {
                            if (earlyUs > -KEYFRAME_DROP_THRESHOLD_US) return false
                            return super.shouldDropBuffersToKeyframe(earlyUs, elapsedRealtimeUs, isLastBuffer)
                        }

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
            setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        }

        val player = ExoPlayer.Builder(context)
            .setRenderersFactory(renderers)
            .setTrackSelector(selector)
            .setLoadControl(loadControl)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .setHandleAudioBecomingNoisy(true)
            .build()
        player.setVideoSurface(videoSurface)
        player.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            /* handleAudioFocus = */ true,
        )
        player.videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT
        player.addListener(this)
        player.playWhenReady = true
        exoPlayer = player
        recoveries = 0
        hasPlayedInSession = false
        lastPositionMs = C.TIME_UNSET
        stalledTicks = 0
        lastHeightsKey = ""

        if (mine != session) {
            releasePlayer()
            return -1
        }

        applyQuality(pendingQuality)
        applyLanguage(pendingLanguage)
        loadSource(player, currentHeaders, currentFormat)
        mainHandler.removeCallbacks(tick)
        mainHandler.postDelayed(tick, 800)
        emitState(force = true)
        return entry.id()
    }

    private fun buildMediaItem(
        url: String,
        format: Format,
        drm: String,
        clearKey: String,
        licenseUrl: String,
        headers: Map<String, String>,
    ): MediaItem {
        val builder = MediaItem.Builder().setUri(url)
        when (format) {
            Format.HLS -> {
                builder.setMimeType("application/x-mpegurl")
                builder.setLiveConfiguration(
                    MediaItem.LiveConfiguration.Builder()
                        .setTargetOffsetMs(HLS_LIVE_TARGET_OFFSET_MS)
                        .setMinOffsetMs(HLS_LIVE_MIN_OFFSET_MS)
                        .setMaxOffsetMs(HLS_LIVE_MAX_OFFSET_MS)
                        .setMinPlaybackSpeed(1f)
                        .setMaxPlaybackSpeed(1f)
                        .build(),
                )
            }
            Format.DASH -> {
                builder.setMimeType("application/dash+xml")
                builder.setLiveConfiguration(
                    MediaItem.LiveConfiguration.Builder()
                        .setTargetOffsetMs(DASH_LIVE_TARGET_OFFSET_MS)
                        .setMinOffsetMs(DASH_LIVE_MIN_OFFSET_MS)
                        .setMaxOffsetMs(DASH_LIVE_MAX_OFFSET_MS)
                        .setMinPlaybackSpeed(1f)
                        .setMaxPlaybackSpeed(1f)
                        .build(),
                )
            }
            Format.PROGRESSIVE -> {
                val path = url.substringBefore('?').substringBefore('#').lowercase()
                when {
                    path.endsWith(".ts") || path.endsWith(".js") || path.endsWith(".pdf") -> builder.setMimeType("video/mp2t")
                    path.endsWith(".mp3") -> builder.setMimeType("audio/mpeg")
                    path.endsWith(".aac") -> builder.setMimeType("audio/aac")
                    path.endsWith(".m4a") -> builder.setMimeType("audio/mp4")
                    path.endsWith(".mp4") || path.endsWith(".m4v") -> builder.setMimeType("video/mp4")
                    path.endsWith(".webm") -> builder.setMimeType("video/webm")
                    path.endsWith(".mkv") -> builder.setMimeType("video/x-matroska")
                }
            }
        }
        if (drm == "clearkey" || drm == "clear_key") {
            val json = ClearKeys.license(clearKey)
            if (json != null) {
                builder.setDrmConfiguration(
                    MediaItem.DrmConfiguration.Builder(C.CLEARKEY_UUID)
                        .setMultiSession(false)
                        .build(),
                )
            }
        } else if (drm.startsWith("widevine") && licenseUrl.isNotBlank()) {
            builder.setDrmConfiguration(
                MediaItem.DrmConfiguration.Builder(C.WIDEVINE_UUID)
                    .setLicenseUri(licenseUrl)
                    .setLicenseRequestHeaders(headers)
                    .setMultiSession(false)
                    .build(),
            )
        }
        return builder.build()
    }

    private fun attachDrm(
        factory: androidx.media3.exoplayer.source.MediaSource.Factory,
        drm: String,
        clearKey: String,
        licenseUrl: String,
        headers: Map<String, String>,
    ) {
        val manager = when {
            drm == "clearkey" || drm == "clear_key" -> {
                val json = ClearKeys.license(clearKey) ?: return
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.CLEARKEY_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(LocalMediaDrmCallback(json))
            }
            drm.startsWith("widevine") && licenseUrl.isNotBlank() -> {
                val callback = HttpMediaDrmCallback(
                    licenseUrl,
                    StreamHttpClient.dataSourceFactory(headers),
                )
                headers.forEach { (name, value) ->
                    if (value.isNotBlank()) callback.setKeyRequestProperty(name, value)
                }
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.WIDEVINE_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(callback)
            }
            else -> return
        }
        factory.setDrmSessionManagerProvider { manager }
    }

    private enum class Format { DASH, HLS, PROGRESSIVE }

    private fun classify(url: String): Format {
        val trimmed = url.trim()
        val path = trimmed.substringBefore('?').substringBefore('#').lowercase()
        return when {
            path.endsWith(".mpd") -> Format.DASH
            path.endsWith(".m3u8") || path.endsWith(".m3u") -> Format.HLS
            path.endsWith(".mp4") || path.endsWith(".m4v") || path.endsWith(".webm") ||
                path.endsWith(".mkv") || path.endsWith(".ts") || path.endsWith(".pdf") ||
                path.endsWith(".js") || path.endsWith(".bin") || path.endsWith(".dat") ||
                path.endsWith(".mp3") || path.endsWith(".aac") || path.endsWith(".flac") ||
                path.endsWith(".wav") || path.endsWith(".m4a") || path.endsWith(".ogg") -> Format.PROGRESSIVE
            trimmed.contains(".mpd", ignoreCase = true) &&
                !trimmed.contains(".m3u8", ignoreCase = true) -> Format.DASH
            trimmed.contains(".m3u8", ignoreCase = true) ||
                trimmed.contains(".m3u", ignoreCase = true) -> Format.HLS
            isRawTransportStream(trimmed) -> Format.PROGRESSIVE
            else -> Format.HLS
        }
    }

    /** Xtream and extension-less HTTP links are raw TS, not an HLS playlist. */
    private fun isRawTransportStream(url: String): Boolean {
        val uri = runCatching { Uri.parse(url) }.getOrNull() ?: return false
        val path = uri.path?.lowercase().orEmpty()
        if (uri.scheme.equals("http", ignoreCase = true) && !path.contains('.')) return true
        return Regex(
            """^https?://[^/]+/(live|stream)/[^/]+/[^/]+/[^/?#]+$""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(url.substringBefore('#'))
    }

    private fun loadSource(player: ExoPlayer, headers: Map<String, String>, format: Format) {
        // Media GETs must never carry license-only nv-authorizations or gateway-only headers.
        val mediaHeaders = PlaybackHttpHeaders.mediaOnly(headers, currentUrl)
        // Live HLS/DASH streams bypass disk SimpleCache to avoid flash I/O stalls on one-shot segments.
        val dataSource = if (format == Format.PROGRESSIVE) {
            StreamHttpClient.cachedDataSourceFactory(context, mediaHeaders)
        } else {
            StreamHttpClient.dataSourceFactory(mediaHeaders)
        }
        val mediaItem = buildMediaItem(
            currentUrl,
            format,
            currentDrm,
            currentClearKey,
            currentLicenseUrl,
            headers,
        )
        val factory = when (format) {
            Format.DASH -> DashMediaSource.Factory(dataSource)
                .setFallbackTargetLiveOffsetMs(DASH_LIVE_TARGET_OFFSET_MS)
                .setLoadErrorHandlingPolicy(liveRetryPolicy())
            Format.HLS -> HlsMediaSource.Factory(dataSource)
                .setAllowChunklessPreparation(false)
                .setPlaylistTrackerFactory { trackerDataSourceFactory, policy, parserFactory ->
                    DefaultHlsPlaylistTracker(
                        trackerDataSourceFactory,
                        policy,
                        parserFactory,
                        PLAYLIST_STUCK_TARGET_DURATION_COEFFICIENT,
                    )
                }
                .setLoadErrorHandlingPolicy(liveRetryPolicy())
            Format.PROGRESSIVE -> ProgressiveMediaSource.Factory(dataSource)
                .setLoadErrorHandlingPolicy(retryPolicy())
        }
        attachDrm(factory, currentDrm, currentClearKey, currentLicenseUrl, headers)
        player.setMediaSource(factory.createMediaSource(mediaItem))
        player.prepare()
        player.playWhenReady = true
    }

    private fun pageHeaders(headers: Map<String, String>, url: String): Map<String, String>? {
        if (headers.keys.any { it.equals("Referer", ignoreCase = true) }) return null
        val uri = runCatching { Uri.parse(url) }.getOrNull() ?: return null
        if (uri.scheme.isNullOrBlank() || uri.host.isNullOrBlank()) return null
        val port = when (uri.port) {
            -1, 80, 443 -> ""
            else -> ":${uri.port}"
        }
        val origin = "${uri.scheme}://${uri.host}$port"
        return LinkedHashMap(headers).apply {
            put("Origin", origin)
            put("Referer", "$origin/")
        }
    }

    private fun applyQuality(quality: String) {
        val selector = trackSelector ?: return
        val currentParams = selector.parameters
        val builder = currentParams.buildUpon().clearOverridesOfType(C.TRACK_TYPE_VIDEO)
        if (quality.equals("Auto", ignoreCase = true)) {
            val hasVideoOverride = currentParams.overrides.values.any { it.type == C.TRACK_TYPE_VIDEO }
            if (!hasVideoOverride &&
                currentParams.maxVideoHeight == AUTO_MAX_HEIGHT &&
                currentParams.maxVideoBitrate == AUTO_MAX_BITRATE &&
                !currentParams.forceHighestSupportedBitrate
            ) {
                return
            }
            builder
                .setMinVideoSize(0, 0)
                .setMaxVideoSize(Int.MAX_VALUE, AUTO_MAX_HEIGHT)
                .setMaxVideoBitrate(AUTO_MAX_BITRATE)
                .setForceHighestSupportedBitrate(false)
            selector.parameters = builder.build()
            return
        }
        val targetHeight = quality.filter { it.isDigit() }.toIntOrNull() ?: DEFAULT_MAX_HEIGHT
        val tracks = exoPlayer?.currentTracks
        var bestGroup: Tracks.Group? = null
        var bestIndex = -1
        var bestDiff = Int.MAX_VALUE
        var bestHeight = Int.MAX_VALUE
        if (tracks != null) {
            for (group in tracks.groups) {
                if (group.type != C.TRACK_TYPE_VIDEO) continue
                for (i in 0 until group.length) {
                    if (!group.isTrackSupported(i)) continue
                    val h = group.getTrackFormat(i).height
                    if (h <= 0) continue
                    val diff = kotlin.math.abs(h - targetHeight)
                    if (diff < bestDiff || (diff == bestDiff && h <= targetHeight && bestHeight > targetHeight)) {
                        bestDiff = diff
                        bestHeight = h
                        bestGroup = group
                        bestIndex = i
                    }
                }
            }
        }
        if (bestGroup != null && bestIndex >= 0) {
            // Skip re-applying when the chosen track is already active to avoid flushing the decoder.
            val existingOverride = currentParams.overrides[bestGroup.mediaTrackGroup]
            if (bestGroup.isTrackSelected(bestIndex) &&
                existingOverride != null &&
                existingOverride.trackIndices == listOf(bestIndex)
            ) {
                return
            }
            builder
                .setMinVideoSize(0, 0)
                .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
                .setMaxVideoBitrate(Int.MAX_VALUE)
                .setForceHighestSupportedBitrate(false)
                .setOverrideForType(TrackSelectionOverride(bestGroup.mediaTrackGroup, bestIndex))
        } else {
            val bitrate = when {
                targetHeight <= 240 -> 600_000
                targetHeight <= 360 -> 1_200_000
                targetHeight <= 480 -> 2_200_000
                targetHeight <= 720 -> 4_500_000
                else -> Int.MAX_VALUE
            }
            builder
                .setMinVideoSize(0, 0)
                .setMaxVideoSize(Int.MAX_VALUE, targetHeight + 60)
                .setMaxVideoBitrate(bitrate)
                .setForceHighestSupportedBitrate(false)
        }
        selector.parameters = builder.build()
    }

    private fun applyLanguage(language: String) {
        val selector = trackSelector ?: return
        val desired = audioAliases(language).toList()
        if (selector.parameters.preferredAudioLanguages == desired) return
        selector.parameters = selector.parameters.buildUpon()
            .setPreferredAudioLanguages(*audioAliases(language))
            .build()
    }

    private fun audioAliases(language: String): Array<String> {
        return if (language.lowercase().startsWith("en")) {
            arrayOf("en", "eng", "en-us", "en-gb")
        } else {
            arrayOf("sw", "swa", "swh", "sw-tz", "sw-ke")
        }
    }

    private fun retryPolicy(): LoadErrorHandlingPolicy = DefaultLoadErrorHandlingPolicy(6)

    private fun liveRetryPolicy(): LoadErrorHandlingPolicy {
        return object : DefaultLoadErrorHandlingPolicy(6) {
            override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
                val code = (loadErrorInfo.exception as? HttpDataSource.InvalidResponseCodeException)?.responseCode
                // Before first frame, fail fast on 401/403/404/410 so header or direct fallback triggers quickly.
                if (!hasPlayedInSession && (code == 401 || code == 403 || code == 404 || code == 410)) {
                    return C.TIME_UNSET
                }
                if (loadErrorInfo.errorCount >= 6) return C.TIME_UNSET
                return (250L * loadErrorInfo.errorCount).coerceAtMost(2_000L)
            }
        }
    }

    private fun recoverLiveEdge(player: ExoPlayer, reason: String) {
        recoveries++
        stalledTicks = 0
        lastPositionMs = C.TIME_UNSET
        mainHandler.removeCallbacks(stallRecovery)
        Log.w(TAG, "recover live playback #$recoveries reason=$reason")
        player.seekToDefaultPosition()
        player.prepare()
        player.playWhenReady = true
    }

    override fun onRenderedFirstFrame() {
        hasPlayedInSession = true
        recoveries = 0
        mainHandler.removeCallbacks(stallRecovery)
        emitState(force = true)
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        val player = exoPlayer
        if (playbackState == Player.STATE_BUFFERING &&
            player != null &&
            player.playWhenReady &&
            hasPlayedInSession &&
            currentFormat != Format.PROGRESSIVE
        ) {
            mainHandler.removeCallbacks(stallRecovery)
            mainHandler.postDelayed(stallRecovery, STALL_RECOVERY_DELAY_MS)
        } else {
            mainHandler.removeCallbacks(stallRecovery)
        }
        if (playbackState == Player.STATE_ENDED &&
            player != null &&
            player.playWhenReady &&
            hasPlayedInSession &&
            currentFormat != Format.PROGRESSIVE &&
            recoveries < MAX_RECOVERIES
        ) {
            recoverLiveEdge(player, "unexpected_ended")
            return
        }
        emitState(force = true)
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isPlaying) {
            hasPlayedInSession = true
            recoveries = 0
            mainHandler.removeCallbacks(stallRecovery)
        }
        emitState(force = true)
    }

    override fun onTracksChanged(tracks: Tracks) {
        val heights = linkedSetOf<Int>()
        var selectedHeight = 0
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_VIDEO) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSupported(i)) continue
                val height = group.getTrackFormat(i).height
                if (height > 0) {
                    heights.add(height)
                    if (group.isTrackSelected(i)) selectedHeight = height
                }
            }
        }
        if (heights.isEmpty()) return
        val key = heights.sorted().joinToString(",")
        if (key != lastHeightsKey) {
            lastHeightsKey = key
            // Lock the chosen fixed resolution immediately so AdaptiveTrackSelection does not
            // switch codecs mid-stream a few seconds later (which freezes Kirin/Huawei decoders).
            if (!pendingQuality.equals("Auto", ignoreCase = true)) {
                applyQuality(pendingQuality)
            }
        }
        val activeQuality = when {
            pendingQuality.equals("Auto", ignoreCase = true) -> "Auto"
            selectedHeight > 0 -> "${selectedHeight}p"
            else -> pendingQuality
        }
        val qualities = heights.sorted().map { "${it}p" } + "Auto"
        emit(
            mapOf(
                "type" to "tracks",
                "qualities" to qualities,
                "languages" to listOf("sw", "en"),
                "activeQuality" to activeQuality,
                "activeLanguage" to pendingLanguage,
            ),
        )
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) {
        if (videoSize.width <= 0 || videoSize.height <= 0) return
        emit(
            mapOf(
                "type" to "videoSize",
                "width" to videoSize.width,
                "height" to videoSize.height,
            ),
        )
    }

    override fun onPlayerError(error: PlaybackException) {
        val player = exoPlayer
        val code = httpStatus(error)
        val livePlaylistException = generateSequence(error as Throwable) { it.cause }.any {
            it.javaClass.simpleName == "PlaylistResetException" ||
                it.javaClass.simpleName == "PlaylistStuckException"
        }
        val transientMidStream = hasPlayedInSession &&
            currentFormat != Format.PROGRESSIVE &&
            (
                error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_UNSPECIFIED ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE ||
                    code == 404 ||
                    code == 410 ||
                    (code != null && code >= 500)
                )
        val recoverable = error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW ||
            livePlaylistException ||
            transientMidStream
        if (player != null && recoverable && recoveries < MAX_RECOVERIES) {
            recoverLiveEdge(player, "error_${code ?: error.errorCode}")
            return
        }
        // Relayed play links carry their own upstream headers; page headers would break them.
        val relayed = PlaybackHttpHeaders.isApiPlayUrl(currentUrl)
        if (player != null && !relayed && (code == 401 || code == 403 || code == 404)) {
            if (!triedRefererOnly &&
                currentHeaders.keys.any { it.equals("Referer", ignoreCase = true) } &&
                currentHeaders.keys.any { it.equals("Origin", ignoreCase = true) }
            ) {
                triedRefererOnly = true
                val refOnly = LinkedHashMap(currentHeaders).apply {
                    keys.filter {
                        it.equals("Origin", ignoreCase = true) ||
                            it.equals("X-Requested-With", ignoreCase = true)
                    }.forEach(::remove)
                }
                currentHeaders = refOnly
                Log.i(TAG, "retry with referer-only headers after HTTP $code keys=${refOnly.keys.sorted()}")
                loadSource(player, refOnly, currentFormat)
                return
            }
            if (!triedPageHeaders) {
                val withPage = pageHeaders(currentHeaders, currentUrl)
                if (withPage != null) {
                    triedPageHeaders = true
                    currentHeaders = withPage
                    Log.i(TAG, "retry with page headers after HTTP $code keys=${withPage.keys.sorted()}")
                    loadSource(player, withPage, currentFormat)
                    return
                }
            }
            if (!triedExoUserAgent) {
                triedExoUserAgent = true
                val exoBare = LinkedHashMap(currentHeaders).apply {
                    keys.filter {
                        it.equals("Referer", ignoreCase = true) ||
                            it.equals("Origin", ignoreCase = true) ||
                            it.equals("X-Requested-With", ignoreCase = true)
                    }.forEach(::remove)
                    put("User-Agent", PlaybackHttpHeaders.EXO_PLAYER_USER_AGENT)
                }
                currentHeaders = exoBare
                Log.i(TAG, "retry with ExoPlayer UA after HTTP $code keys=${exoBare.keys.sorted()}")
                loadSource(player, exoBare, currentFormat)
                return
            }
            if (!triedBareHeaders &&
                currentHeaders.keys.any {
                    it.equals("Referer", ignoreCase = true) ||
                        it.equals("Origin", ignoreCase = true) ||
                        it.equals("X-Requested-With", ignoreCase = true)
                }
            ) {
                triedBareHeaders = true
                val bare = LinkedHashMap(currentHeaders).apply {
                    keys.filter {
                        it.equals("Referer", ignoreCase = true) ||
                            it.equals("Origin", ignoreCase = true) ||
                            it.equals("X-Requested-With", ignoreCase = true)
                    }.forEach(::remove)
                    put("User-Agent", PlaybackHttpHeaders.USER_AGENT)
                }
                currentHeaders = bare
                Log.i(TAG, "retry with bare headers after HTTP $code keys=${bare.keys.sorted()}")
                loadSource(player, bare, currentFormat)
                return
            }
        }
        val badContainer = error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED ||
            error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED ||
            error.errorCode == PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED ||
            code == 404
        if (player != null && badContainer && !relayed && !triedOtherFormat && currentFormat != Format.DASH) {
            triedOtherFormat = true
            currentFormat = if (currentFormat == Format.HLS) Format.PROGRESSIVE else Format.HLS
            Log.i(TAG, "retry format=$currentFormat after ${code ?: error.errorCode}")
            loadSource(player, currentHeaders, currentFormat)
            return
        }
        Log.e(TAG, "playback failed code=$code", error)
        emit(mapOf("type" to "error", "message" to "Video haikuweza kuchezwa."))
    }

    private fun httpStatus(error: PlaybackException): Int? {
        return generateSequence(error as Throwable) { it.cause }
            .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
            .firstOrNull()
            ?.responseCode
    }

    private fun emitState(force: Boolean) {
        val player = exoPlayer ?: return
        val buffering = player.playbackState == Player.STATE_BUFFERING && !player.isPlaying
        emit(
            mapOf(
                "type" to "state",
                "playing" to player.isPlaying,
                "buffering" to buffering,
                "position" to player.currentPosition / 1000.0,
                "duration" to if (player.duration > 0 && player.duration != C.TIME_UNSET) {
                    player.duration / 1000.0
                } else {
                    0.0
                },
                "force" to force,
            ),
        )
    }

    private fun emit(payload: Map<String, Any?>) {
        val sink = eventSink ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }

    private fun releasePlayer() {
        mainHandler.removeCallbacks(tick)
        mainHandler.removeCallbacks(stallRecovery)
        hasPlayedInSession = false
        lastPositionMs = C.TIME_UNSET
        stalledTicks = 0
        exoPlayer?.removeListener(this)
        exoPlayer?.clearVideoSurface()
        exoPlayer?.release()
        exoPlayer = null
        trackSelector = null
        surface?.release()
        surface = null
        textureEntry?.release()
        textureEntry = null
        activeTextureId = -1
    }

    companion object {
        private const val TAG = "WashaPlayer"
        private const val METHOD = "washatv/native_player"
        private const val EVENTS = "washatv/native_player_events"
        private const val TICK_INTERVAL_MS = 800L
        private const val FROZEN_TICKS_LIMIT = 8
        private const val MIN_BUFFER_MS = 20_000
        private const val MAX_BUFFER_MS = 50_000
        private const val BUFFER_FOR_PLAYBACK_MS = 1_200
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 2_500
        private const val BACK_BUFFER_MS = 0
        private const val AUDIO_MIN_BUFFER_US = 1_000_000
        private const val AUDIO_MAX_BUFFER_US = 2_000_000
        private const val HLS_LIVE_TARGET_OFFSET_MS = 8_000L
        private const val HLS_LIVE_MIN_OFFSET_MS = 3_000L
        private const val HLS_LIVE_MAX_OFFSET_MS = 25_000L
        private const val DASH_LIVE_TARGET_OFFSET_MS = 12_000L
        private const val DASH_LIVE_MIN_OFFSET_MS = 4_000L
        private const val DASH_LIVE_MAX_OFFSET_MS = 30_000L
        private const val PLAYLIST_STUCK_TARGET_DURATION_COEFFICIENT = 10.0
        private const val MAX_DROPPED_VIDEO_FRAMES_TO_NOTIFY = 50
        private const val LATE_FRAME_GRACE_US = 150_000L
        private const val KEYFRAME_DROP_THRESHOLD_US = 2_500_000L
        private const val STALL_RECOVERY_DELAY_MS = 7_000L
        private const val MAX_RECOVERIES = 5
        private const val DEFAULT_MAX_HEIGHT = 360
        private const val DEFAULT_MAX_BITRATE = 1_200_000
        private const val AUTO_MAX_HEIGHT = 1080
        private const val AUTO_MAX_BITRATE = 8_000_000
    }
}
