package com.washatv

import android.content.pm.ActivityInfo
import android.os.Bundle
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.washatv.domain.model.DrmData
import com.washatv.domain.model.DrmType
import com.washatv.domain.model.PlaybackState
import com.washatv.domain.model.PlayerMode
import com.washatv.domain.model.StreamSession
import com.washatv.player.GatewayEmbedResolver
import com.washatv.player.OrizonPlayerFactory
import com.washatv.player.PlaybackHttpHeaders
import com.washatv.player.PlaybackPreferences
import com.washatv.player.StreamSessionBuilder
import com.washatv.player.StreamUrlClassifier
import com.washatv.player.WebViewEngine
import org.json.JSONArray
import java.util.concurrent.Executors

/**
 * Orizon TV landscape player with format retry + WebView failover for gateway pages.
 */
@OptIn(UnstableApi::class)
class OrizonPlayerActivity : AppCompatActivity() {

    companion object {
        private const val TAG = "OrizonPlayer"
        private const val MAX_SAME_FORMAT_RETRIES = 4
        private const val MAX_PLAYLIST_RESET_RELOADS = 4

        private enum class ZoomMode(
            val key: String,
            val labelRes: Int,
            val resizeMode: Int,
            val cssObjectFit: String,
        ) {
            FIT(
                "fit",
                R.string.zoom_mode_fit,
                AspectRatioFrameLayout.RESIZE_MODE_FIT,
                "contain",
            ),
            CONTAIN(
                "contain",
                R.string.zoom_mode_contain,
                AspectRatioFrameLayout.RESIZE_MODE_FIXED_WIDTH,
                "contain",
            ),
            KUZA(
                "kuza",
                R.string.zoom_mode_kuza,
                AspectRatioFrameLayout.RESIZE_MODE_ZOOM,
                "cover",
            ),
            JAZA(
                "jaza",
                R.string.zoom_mode_jaza,
                AspectRatioFrameLayout.RESIZE_MODE_FILL,
                "fill",
            ),
            ;

            fun next(): ZoomMode {
                val all = entries
                return all[(ordinal + 1) % all.size]
            }

            companion object {
                fun fromKey(raw: String?): ZoomMode {
                    val k = raw?.trim()?.lowercase().orEmpty()
                    return entries.firstOrNull { it.key == k }
                        ?: when (k) {
                            "zoom" -> KUZA
                            "fill", "stretch" -> JAZA
                            else -> FIT
                        }
                }
            }
        }
    }

    private var player: ExoPlayer? = null
    private var webViewEngine: WebViewEngine? = null
    private lateinit var playerView: PlayerView
    private lateinit var webContainer: FrameLayout
    private lateinit var zoomFab: TextView
    private lateinit var factory: OrizonPlayerFactory
    private lateinit var session: StreamSession
    private var playbackPreferences = PlaybackPreferences.current()
    private var zoomMode: ZoomMode = ZoomMode.FIT

    private val formatQueue = ArrayDeque<OrizonPlayerFactory.Format>()
    private val fallbackTargets = ArrayDeque<FallbackTarget>()
    private var handlingError = false
    private var activeFormat = OrizonPlayerFactory.Format.HLS
    private var sameFormatRetries = 0
    private var playlistResetReloads = 0
    private var playbackProven = false
    /** Original embed/gateway URL when we resolve to a direct MPD for ExoPlayer. */
    private var gatewayFallbackUrl: String? = null
    private val gatewayResolveExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableScreenshotBlocking()
        if (CaptureProtection.findEnabledCaptureApps(this).isNotEmpty()) {
            finish()
            return
        }
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        WindowCompat.setDecorFitsSystemWindows(window, false)
        applyImmersiveFullscreen()
        setContentView(R.layout.activity_orizon_player)

        val extras = intent.extras
        if (extras == null) {
            finish()
            return
        }
        session = try {
            StreamSessionBuilder.fromFlutterBundle(extras)
        } catch (e: Exception) {
            Log.e(TAG, "Invalid playback bundle", e)
            showUnavailableAndFinish()
            return
        }
        if (session.mpdUrl.isEmpty()) {
            showUnavailableAndFinish()
            return
        }

        parseFallbackUrls(extras.getString("fallbackStreamsJson"))
        playbackPreferences = readPlaybackPreferences(extras)
        PlaybackPreferences.update(
            dataSaver = playbackPreferences.dataSaver,
            defaultQuality = playbackPreferences.defaultQuality,
            videoZoomMode = playbackPreferences.videoZoomMode,
        )
        factory = OrizonPlayerFactory(this)
        playerView = findViewById(R.id.player_view)
        webContainer = findViewById(R.id.webview_container)
        zoomFab = findViewById(R.id.zoom_fab)
        zoomFab.contentDescription = getString(R.string.zoom_fab_cd)
        zoomFab.setOnClickListener { cycleZoomMode() }
        applyVideoZoom(extras)
        playerView.setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
        playerView.keepScreenOn = true
        playerView.controllerAutoShow = true
        playerView.setErrorMessageProvider { _: PlaybackException ->
            android.util.Pair(0, getString(R.string.channel_unavailable_message))
        }

        val classified = factory.lockedFormat(session.mpdUrl) ?: factory.classify(session.mpdUrl)
        Log.i(TAG, "open classified=$classified url=${safeUrlForLogs(session.mpdUrl)}")
        if (classified == OrizonPlayerFactory.Format.GATEWAY) {
            resolveGatewayThenPlay()
        } else {
            enqueueFormats(classified)
            startExo(classified)
        }
    }

    /**
     * Embed pages often wrap Widevine DASH behind a JSON API. Prefer ExoPlayer
     * (reliable on Android) and only fall back to WebView if resolve fails.
     */
    private fun resolveGatewayThenPlay() {
        val gatewayUrl = session.mpdUrl
        gatewayFallbackUrl = gatewayUrl
        gatewayResolveExecutor.execute {
            val resolved = try {
                GatewayEmbedResolver.resolve(gatewayUrl)
            } catch (e: Exception) {
                Log.w(TAG, "gateway resolve failed: ${e.message}")
                null
            }
            runOnUiThread {
                if (isFinishing) return@runOnUiThread
                if (resolved != null && resolved.streamUrl.isNotEmpty()) {
                    Log.i(
                        TAG,
                        "gateway resolved drm=${resolved.drmType} url=${safeUrlForLogs(resolved.streamUrl)}",
                    )
                    val keys = StreamSessionBuilder.parseClearKeys(resolved.clearKeyHex)
                    val drmType = when {
                        keys.isNotEmpty() -> DrmType.CLEARKEY
                        resolved.drmType == DrmType.WIDEVINE && resolved.licenseUrl.isNotEmpty() ->
                            DrmType.WIDEVINE
                        else -> DrmType.NONE
                    }
                    val drmHeaders = if (
                        drmType == DrmType.WIDEVINE && resolved.authToken.isNotEmpty()
                    ) {
                        mapOf("nv-authorizations" to resolved.authToken)
                    } else {
                        null
                    }
                    val pageHeaders = linkedMapOf<String, String>()
                    session.headers.forEach { (key, value) ->
                        if (!key.equals("nv-authorizations", ignoreCase = true)) {
                            pageHeaders[key] = value
                        }
                    }
                    if (!PlaybackHttpHeaders.isApiPlayUrl(resolved.streamUrl)) {
                        if (resolved.referer.isNotEmpty()) pageHeaders["Referer"] = resolved.referer
                        if (resolved.origin.isNotEmpty()) pageHeaders["Origin"] = resolved.origin
                    }
                    Log.i(TAG, "gateway resolved drm=$drmType keys=${keys.size}")
                    session = session.copy(
                        mpdUrl = resolved.streamUrl,
                        licenseUrl = if (drmType == DrmType.CLEARKEY) "" else resolved.licenseUrl,
                        drmType = drmType,
                        drmData = DrmData(
                            keys = keys.takeIf { it.isNotEmpty() },
                            headers = drmHeaders,
                        ),
                        headers = pageHeaders,
                        playerMode = PlayerMode.EXO,
                    )
                    val format = factory.lockedFormat(session.mpdUrl)
                        ?: factory.classify(session.mpdUrl)
                    if (format == OrizonPlayerFactory.Format.GATEWAY) {
                        startWebView()
                    } else {
                        enqueueFormats(format)
                        startExo(format)
                    }
                } else {
                    Log.i(TAG, "gateway resolve empty — WebView")
                    startWebView()
                }
            }
        }
    }

    private fun readPlaybackPreferences(extras: Bundle): PlaybackPreferences {
        val dataSaver = extras.getBoolean("dataSaver")
        val defaultQuality = extras.getString("defaultQuality")?.trim().orEmpty()
        val zoom = extras.getString("videoZoomMode")?.lowercase().orEmpty().ifEmpty { "fit" }
        return PlaybackPreferences(
            dataSaver = dataSaver,
            defaultQuality = defaultQuality,
            videoZoomMode = zoom,
        )
    }

    private fun applyVideoZoom(extras: Bundle) {
        val modeKey = playbackPreferences.videoZoomMode.ifEmpty {
            extras.getString("videoZoomMode")?.lowercase().orEmpty().ifEmpty { "fit" }
        }
        zoomMode = ZoomMode.fromKey(modeKey)
        applyZoomMode(showToast = false)
    }

    private fun cycleZoomMode() {
        zoomMode = zoomMode.next()
        applyZoomMode(showToast = true)
        PlaybackPreferences.update(
            dataSaver = playbackPreferences.dataSaver,
            defaultQuality = playbackPreferences.defaultQuality,
            videoZoomMode = zoomMode.key,
        )
        playbackPreferences = playbackPreferences.copy(videoZoomMode = zoomMode.key)
    }

    private fun applyZoomMode(showToast: Boolean) {
        playerView.resizeMode = zoomMode.resizeMode
        zoomFab.text = getString(zoomMode.labelRes)
        applyWebViewZoomCss()
        if (showToast) {
            Toast.makeText(this, getString(zoomMode.labelRes), Toast.LENGTH_SHORT).show()
        }
    }

    private fun applyWebViewZoomCss() {
        val fit = zoomMode.cssObjectFit
        webViewEngine?.getWebView()?.evaluateJavascript(
            """
            (function(){
              try{
                var s=document.getElementById('washa-zoom-style');
                if(!s){
                  s=document.createElement('style');
                  s.id='washa-zoom-style';
                  (document.head||document.documentElement).appendChild(s);
                }
                s.textContent='video,video.shaka-video{object-fit:$fit!important;width:100%!important;height:100%!important;}';
                var v=document.querySelector('video');
                if(v){v.style.objectFit='$fit';v.style.width='100%';v.style.height='100%';}
              }catch(e){}
            })();
            """.trimIndent(),
            null,
        )
    }

    private fun enqueueFormats(first: OrizonPlayerFactory.Format) {
        formatQueue.clear()
        sameFormatRetries = 0
        // A known playlist or file stays on that parser. Trying DASH on `#EXTM3U` stops the stream.
        if (factory.lockedFormat(session.mpdUrl) != null) return
        val rest = listOf(
            OrizonPlayerFactory.Format.HLS,
            OrizonPlayerFactory.Format.DASH,
            OrizonPlayerFactory.Format.PROGRESSIVE,
        ).filter { it != first }
        formatQueue.addAll(rest)
    }

    private fun startExo(format: OrizonPlayerFactory.Format) {
        handlingError = false
        activeFormat = format
        try {
            val exo = player ?: factory.createPlayer(
                session.preferredAudioLanguage,
                playbackPreferences,
            ).also { created ->
                created.addListener(object : Player.Listener {
                    override fun onPlaybackStateChanged(playbackState: Int) {
                        if (playbackState == Player.STATE_READY) {
                            playbackProven = true
                            sameFormatRetries = 0
                            playlistResetReloads = 0
                            // Picture already came from this parser. DASH on an m3u8 body stops it.
                            formatQueue.clear()
                        }
                    }

                    override fun onPlayerError(error: PlaybackException) {
                        handlePlaybackError(error)
                    }
                })
                player = created
                playerView.player = created
            }
            playerView.visibility = View.VISIBLE
            webContainer.visibility = View.GONE
            if (exo.mediaItemCount > 0) {
                exo.stop()
                exo.clearMediaItems()
            }
            factory.play(exo, session, format)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start Exo format=$format", e)
            retryOrFail()
        }
    }

    private fun startWebView() {
        handlingError = false
        Log.i(TAG, "failover → WebView url=${safeUrlForLogs(session.mpdUrl)}")
        try {
            playerView.player = null
            player?.release()
            player = null
            playerView.visibility = View.GONE
            webContainer.visibility = View.VISIBLE
            webViewEngine?.release()
            val engine = WebViewEngine(
                context = this,
                onPlaybackStateChanged = { state ->
                    if (state == PlaybackState.ENDED) showUnavailableAndFinish()
                },
                onError = { err ->
                    Log.e(TAG, "WebView error $err")
                    showUnavailableAndFinish()
                },
            )
            engine.initialize(session)
            val web = engine.getWebView()
            if (web != null) {
                (web.parent as? ViewGroup)?.removeView(web)
                webContainer.removeAllViews()
                webContainer.addView(
                    web,
                    FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    ),
                )
            }
            webViewEngine = engine
            zoomFab.bringToFront()
            // Page video may appear a moment later — re-apply object-fit.
            zoomFab.postDelayed({ applyWebViewZoomCss() }, 1500L)
            zoomFab.postDelayed({ applyWebViewZoomCss() }, 4000L)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start WebView", e)
            showUnavailableAndFinish()
        }
    }

    private fun handlePlaybackError(error: PlaybackException) {
        if (isFinishing || handlingError) return
        if (factory.isHlsPlaylistReset(error)) {
            if (playlistResetReloads < MAX_PLAYLIST_RESET_RELOADS) {
                playlistResetReloads += 1
                handlingError = true
                Log.w(TAG, "Live HLS playlist restarted — reloading $activeFormat ($playlistResetReloads)")
                startExo(activeFormat)
                return
            }
        }
        handlingError = true
        Log.e(
            TAG,
            "Playback error ${error.errorCode} url=${safeUrlForLogs(session.mpdUrl)} cause=${error.cause?.message}",
            error,
        )
        retryOrFail(isHttpAccessError(error))
    }

    private fun isHttpAccessError(error: PlaybackException): Boolean {
        val message = generateSequence(error.cause) { it.cause }
            .mapNotNull { it.message?.lowercase() }
            .joinToString(" ")
        return error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS ||
            message.contains("response code: 403") ||
            message.contains("response code: 401") ||
            message.contains("response code: 404")
    }

    private fun retryOrFail(httpAccessError: Boolean = false) {
        val locked = factory.lockedFormat(session.mpdUrl)
        if (locked != null || playbackProven) {
            val format = locked ?: activeFormat
            if (sameFormatRetries < MAX_SAME_FORMAT_RETRIES) {
                sameFormatRetries += 1
                Log.w(TAG, "reload format=$format attempt=$sameFormatRetries")
                startExo(format)
                return
            }
            Log.w(TAG, "format=$format exhausted — not switching parser")
        } else {
            if (httpAccessError) {
                formatQueue.clear()
                Log.w(TAG, "HTTP access error — skip format retries")
            }
            val nextFormat = formatQueue.removeFirstOrNull()
            if (nextFormat != null) {
                Log.w(TAG, "retry format=$nextFormat")
                startExo(nextFormat)
                return
            }
        }
        val nextTarget = fallbackTargets.removeFirstOrNull()
        if (nextTarget != null) {
            Log.w(TAG, "retry fallback url=${safeUrlForLogs(nextTarget.url)}")
            session = sessionForFallback(nextTarget)
            val nextUrl = nextTarget.url
            val classified = factory.lockedFormat(nextUrl) ?: factory.classify(nextUrl)
            if (classified == OrizonPlayerFactory.Format.GATEWAY) {
                startWebView()
            } else {
                enqueueFormats(classified)
                startExo(classified)
            }
            return
        }
        val gatewayUrl = gatewayFallbackUrl
        if (webViewEngine == null && !gatewayUrl.isNullOrBlank()) {
            Log.w(TAG, "Exo failed after gateway resolve — WebView fallback")
            session = session.copy(
                mpdUrl = gatewayUrl,
                licenseUrl = "",
                drmType = DrmType.NONE,
                drmData = DrmData(headers = null),
                playerMode = PlayerMode.WEB,
            )
            gatewayFallbackUrl = null
            startWebView()
            return
        }
        if (webViewEngine == null &&
            factory.classify(session.mpdUrl) == OrizonPlayerFactory.Format.GATEWAY
        ) {
            startWebView()
            return
        }
        showUnavailableAndFinish()
    }

    private fun parseFallbackUrls(json: String?) {
        if (json.isNullOrBlank()) return
        try {
            val arr = JSONArray(json)
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val url = obj.optString("url").trim()
                    .ifEmpty { obj.optString("streamUrl").trim() }
                    .ifEmpty { obj.optString("stream_url").trim() }
                if (url.isEmpty() || url == session.mpdUrl) continue
                val headers = linkedMapOf<String, String>()
                obj.optJSONObject("headers")?.let { raw ->
                    val names = raw.keys()
                    while (names.hasNext()) {
                        val name = names.next()
                        val value = raw.optString(name).trim()
                        if (value.isNotEmpty()) headers[name] = value
                    }
                }
                val clearKey = obj.optString("clearKeyHex").trim()
                    .ifEmpty { obj.optString("drmClearKey").trim() }
                    .ifEmpty { obj.optString("drm_clear_key").trim() }
                fallbackTargets.add(
                    FallbackTarget(
                        url = url,
                        licenseUrl = obj.optString("licenseUrl").trim(),
                        drmType = obj.optString("drmType").trim(),
                        clearKeyHex = clearKey,
                        headers = headers,
                    ),
                )
            }
        } catch (e: Exception) {
            Log.w(TAG, "fallbackStreamsJson parse failed", e)
        }
    }

    private fun sessionForFallback(target: FallbackTarget): StreamSession {
        val keys = StreamSessionBuilder.parseClearKeys(target.clearKeyHex)
        val drmType = when {
            StreamUrlClassifier.shouldUseWebViewForUrl(target.url) -> DrmType.NONE
            keys.isNotEmpty() -> DrmType.CLEARKEY
            target.drmType.contains("WIDEVINE", ignoreCase = true) && target.licenseUrl.isNotEmpty() ->
                DrmType.WIDEVINE
            target.drmType.contains("PLAYREADY", ignoreCase = true) && target.licenseUrl.isNotEmpty() ->
                DrmType.PLAYREADY
            else -> DrmType.NONE
        }
        val nv = target.headers.entries
            .firstOrNull { it.key.equals("nv-authorizations", ignoreCase = true) }
            ?.value
            ?.trim()
            .orEmpty()
        val pageHeaders = linkedMapOf<String, String>()
        target.headers.forEach { (key, value) ->
            if (!key.equals("nv-authorizations", ignoreCase = true)) pageHeaders[key] = value
        }
        return session.copy(
            mpdUrl = target.url,
            licenseUrl = if (drmType == DrmType.CLEARKEY) "" else target.licenseUrl,
            drmType = drmType,
            drmData = DrmData(
                keys = keys.takeIf { it.isNotEmpty() },
                headers = if (drmType == DrmType.WIDEVINE && nv.isNotEmpty()) {
                    mapOf("nv-authorizations" to nv)
                } else {
                    null
                },
            ),
            headers = pageHeaders,
            playerMode = if (StreamUrlClassifier.shouldUseWebViewForUrl(target.url)) {
                PlayerMode.WEB
            } else {
                PlayerMode.EXO
            },
        )
    }

    private data class FallbackTarget(
        val url: String,
        val licenseUrl: String,
        val drmType: String,
        val clearKeyHex: String,
        val headers: Map<String, String>,
    )

    override fun onPause() {
        super.onPause()
        player?.pause()
        webViewEngine?.pause()
    }

    override fun onResume() {
        super.onResume()
        if (CaptureProtection.findEnabledCaptureApps(this).isNotEmpty()) {
            player?.pause()
            webViewEngine?.pause()
            finish()
            return
        }
        applyImmersiveFullscreen()
        player?.play()
        webViewEngine?.play()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyImmersiveFullscreen()
    }

    override fun onDestroy() {
        playerView.player = null
        player?.release()
        player = null
        webViewEngine?.release()
        webViewEngine = null
        gatewayResolveExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun applyImmersiveFullscreen() {
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        val controller = WindowInsetsControllerCompat(window, window.decorView)
        controller.hide(WindowInsetsCompat.Type.systemBars())
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        window.decorView.systemUiVisibility = (
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            )
    }

    private fun showUnavailableAndFinish() {
        if (isFinishing) return
        try {
            val msg = getString(R.string.channel_unavailable_message)
                .ifBlank { "Channel haipatikani sasa." }
            AlertDialog.Builder(this)
                .setMessage(msg)
                .setPositiveButton(R.string.ok_understood) { _, _ -> finish() }
                .setOnCancelListener { finish() }
                .setCancelable(true)
                .show()
        } catch (_: Exception) {
            finish()
        }
    }
}
