package com.washatv.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.washatv.BuildConfig
import com.washatv.safeUrlForLogs
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import com.washatv.domain.model.PlaybackState
import com.washatv.domain.model.StreamQuality
import com.washatv.domain.model.StreamSession

/**
 * WebView engine for PHP / gateway pages. Quality and audio are applied via
 * [GatewayPlaybackJs] against in-page Shaka / hls.js players.
 */
class WebViewEngine(
    private val context: Context,
    private val onPlaybackStateChanged: (PlaybackState) -> Unit,
    private val onError: (String) -> Unit,
) {
    private var webView: WebView? = null
    private var currentSession: StreamSession? = null
    private var jsInterface: WebViewJsInterface? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var playbackStarted = false
    private var playbackApisInjected = false
    private var userPickedQuality = false
    private var selectedQuality: StreamQuality = StreamQuality.QUALITY_360P
    private var preferredAudioLanguage = "sw"
    private var lastLoadedAudioLanguage = ""
    private var audioLanguageConfirmed = false
    private var pageLoadGeneration = 0
    private var pageFinishRunnable: Runnable? = null
    private val pendingRunnables = mutableListOf<Runnable>()
    private var pageReadyPolls = 0

    companion object {
        private const val TAG = "EaMaxAudio"
        private const val QUALITY_TAG = "EaMaxQuality"
    }

    private fun shouldUseWebView(url: String): Boolean {
        val u = url.trim().lowercase()
        return u.contains(".php") || u.contains(".html") ||
            (u.startsWith("http") && !u.contains(".mpd") && !u.contains(".m3u8"))
    }

    private fun acceptLanguageFor(lang: String): String =
        if (lang == "en") "en-US,en;q=0.9,sw;q=0.8" else "sw-TZ,sw;q=0.9,en;q=0.8"

    private fun buildLoadHeaders(
        session: StreamSession,
        audioLang: String = preferredAudioLanguage,
    ): Map<String, String> {
        val lang = normalizeAudioLanguage(audioLang)
        val h = PlaybackHttpHeaders.merge(session.headers, session.mpdUrl)
        if (session.token.isNotBlank() &&
            !h.keys.any { it.equals("Authorization", ignoreCase = true) }
        ) {
            h["Authorization"] = "Bearer ${session.token}"
        }
        h["Accept"] = "text/html,application/xhtml+xml,*/*;q=0.8"
        h["Accept-Language"] = acceptLanguageFor(lang)
        h.keys.filter { it.equals("nv-authorizations", ignoreCase = true) }
            .forEach { h.remove(it) }
        return h
    }

    fun initialize(streamSession: StreamSession) {
        currentSession = streamSession
        playbackStarted = false
        playbackApisInjected = false
        applySavedQuality()
        preferredAudioLanguage = normalizeAudioLanguage(streamSession.preferredAudioLanguage)
        lastLoadedAudioLanguage = preferredAudioLanguage
        cancelPendingRunnables()

        val url = streamSession.mpdUrl
        val headers = buildLoadHeaders(streamSession, preferredAudioLanguage)
        val isExternalWebPage = shouldUseWebView(url)

        Log.d(TAG, "initialize url=${safeUrlForLogs(url)} audio=$preferredAudioLanguage " +
            "Accept-Language=${headers["Accept-Language"]}")

        try {
            val ua = headers["User-Agent"]?.takeIf { it.isNotBlank() }
                ?: GatewayWebViewHelper.browserUserAgent(context)
            webView = WebView(context).apply {
                GatewayWebViewHelper.applySettings(this, context, ua)

                webViewClient = object : WebViewClient() {
                    override fun onPageStarted(
                        view: WebView?,
                        startedUrl: String?,
                        favicon: android.graphics.Bitmap?,
                    ) {
                        pageLoadGeneration++
                        view?.evaluateJavascript(GatewayWebViewHelper.EME_L3_COMPAT_JS, null)
                        pageFinishRunnable?.let { mainHandler.removeCallbacks(it) }
                        pageFinishRunnable = null
                        playbackStarted = false
                        playbackApisInjected = false
                        audioLanguageConfirmed = false
                        onPlaybackStateChanged(PlaybackState.BUFFERING)
                    }

                    override fun onLoadResource(view: WebView?, resUrl: String?) {
                        if (BuildConfig.DEBUG && resUrl != null &&
                            !Regex("""\.(png|jpe?g|gif|webp|svg|css|woff2?|ico)(\?|$)""", RegexOption.IGNORE_CASE)
                                .containsMatchIn(resUrl)
                        ) {
                            Log.d("WashaNet", resUrl.take(500))
                        }
                    }

                    override fun onPageFinished(view: WebView?, finishedUrl: String?) {
                        super.onPageFinished(view, finishedUrl)
                        // Re-assert EME compat after document scripts (Shaka polyfills) load.
                        view?.evaluateJavascript(GatewayWebViewHelper.EME_L3_COMPAT_JS, null)
                        if (BuildConfig.DEBUG) {
                            mainHandler.postDelayed({ dumpPageForDebug(view) }, 7000)
                        }
                        if (!isExternalWebPage) return
                        schedulePageReadyPoll()
                    }

                    override fun onReceivedError(
                        view: WebView?,
                        request: android.webkit.WebResourceRequest?,
                        error: android.webkit.WebResourceError?,
                    ) {
                        if (request?.isForMainFrame == true) {
                            Log.e(TAG, "main frame error: ${error?.description} url=${safeUrlForLogs(request.url.toString())}")
                        }
                    }

                    override fun onReceivedHttpError(
                        view: WebView?,
                        request: android.webkit.WebResourceRequest?,
                        errorResponse: android.webkit.WebResourceResponse?,
                    ) {
                        if (request?.isForMainFrame == true) {
                            Log.w(
                                TAG,
                                "HTTP ${errorResponse?.statusCode} url=${safeUrlForLogs(request.url.toString())}",
                            )
                        }
                    }
                }

                webChromeClient = GatewayWebViewHelper.createChromeClient(this) { msg ->
                    Log.d(
                        "ShakaConsole",
                        "[${msg?.messageLevel()}] ${msg?.message()} — ${msg?.sourceId()}:${msg?.lineNumber()}",
                    )
                }

                jsInterface = WebViewJsInterface(
                    onPlaybackStateChanged = onPlaybackStateChanged,
                    onError = onError,
                    onAudioProbe = { wanted, applied ->
                        if (applied && wanted == preferredAudioLanguage) {
                            audioLanguageConfirmed = true
                        }
                    },
                    onQualityProbe = { wanted, maxH, activeH, applied ->
                        if (applied) {
                            Log.d(QUALITY_TAG, "quality confirmed wanted=$wanted maxH=$maxH activeH=$activeH")
                        }
                    },
                )
                addJavascriptInterface(jsInterface!!, "ShakaPlayerBridge")
                if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                    WebViewCompat.addDocumentStartJavaScript(
                        this,
                        GatewayWebViewHelper.EME_L3_COMPAT_JS,
                        setOf("*"),
                    )
                }
            }

            val wv = webView ?: return
            wv.settings.userAgentString = ua
            if (isExternalWebPage) {
                Log.d(TAG, "load gateway ua=${ua.take(80)}")
                wv.loadUrl(url, headers)
                onPlaybackStateChanged(PlaybackState.BUFFERING)
            } else {
                wv.loadUrl("about:blank")
            }
        } catch (e: Exception) {
            onError("Failed to initialize WebView: ${e.message}")
        }
    }

    /** Debug only: saves the live gateway DOM so DRM / manifest setup can be inspected with adb. */
    private fun dumpPageForDebug(view: WebView?) {
        view?.evaluateJavascript("(function(){return document.documentElement.outerHTML;})()") { raw ->
            try {
                val html = org.json.JSONTokener(raw ?: "").nextValue() as? String
                if (html != null) {
                    java.io.File(context.filesDir, "page_dump.html").writeText(html)
                    Log.d("WashaPage", "dumped page_dump.html chars=${html.length}")
                }
            } catch (e: Exception) {
                Log.w("WashaPage", "dump failed: ${e.message}")
            }
        }
    }

    private fun schedulePageReadyPoll() {
        pageReadyPolls = 0
        pollPageReady()
    }

    private fun pollPageReady() {
        val w = webView ?: return
        val gen = pageLoadGeneration
        w.evaluateJavascript(GatewayWebViewHelper.PAGE_PROBE_JS) { raw ->
            if (gen != pageLoadGeneration) return@evaluateJavascript
            val state = raw?.trim()?.trim('"') ?: "waiting"
            Log.d(TAG, "page probe=$state poll=$pageReadyPolls")
            when (state) {
                "video" -> handlePageReady()
                "captcha" -> {
                    pageReadyPolls++
                    if (pageReadyPolls < 90) {
                        postDelayed({ pollPageReady() }, 1000L)
                    } else {
                        Log.w(TAG, "reCAPTCHA still visible after timeout — continuing anyway")
                        handlePageReady()
                    }
                }
                else -> {
                    pageReadyPolls++
                    if (pageReadyPolls < 45) {
                        postDelayed({ pollPageReady() }, 1000L)
                    } else {
                        handlePageReady()
                    }
                }
            }
        }
    }

    private fun handlePageReady() {
        Log.d(TAG, "page ready audio=$preferredAudioLanguage")
        ensurePlaybackApisInjected()
        nudgeVideoPlay()
        applyQualityAfterPageLoad()
        audioLanguageConfirmed = false
        applyAudioLanguageJs(preferredAudioLanguage, scheduleRetries = true)
        onPlaybackStateChanged(PlaybackState.PLAYING)
        playbackStarted = true
    }

    fun play() = nudgeVideoPlay()

    fun pauseForHandoff() {
        pause()
        webView?.onPause()
        webView?.pauseTimers()
    }

    fun resumeAfterHandoff() {
        webView?.onResume()
        webView?.resumeTimers()
        if (playbackStarted) play()
    }

    fun pause() {
        webView?.evaluateJavascript(
            "(function(){try{var v=document.querySelector('video');if(v)v.pause();}catch(e){}})();",
            null,
        )
    }

    fun isPlaying(): Boolean = playbackStarted

    private fun nudgeVideoPlay() {
        webView?.evaluateJavascript(
            "(function(){" +
                "function playIn(doc){" +
                "try{var v=doc.querySelector('video');if(v){var p=v.play();if(p&&p.catch)p.catch(function(){});return true;}}catch(e){}" +
                "var iframes=doc.querySelectorAll('iframe');" +
                "for(var i=0;i<iframes.length;i++){try{var d=iframes[i].contentDocument||iframes[i].contentWindow.document;if(d&&playIn(d))return true;}catch(e){}}" +
                "return false;" +
                "}" +
                "playIn(document);" +
                "})();",
            null,
        )
    }

    fun stop() {
        webView?.stopLoading()
        webView?.loadUrl("about:blank")
    }

    private fun applySavedQuality() {
        val prefs = PlaybackPreferences.current()
        val saved = if (prefs.dataSaver) {
            StreamQuality.QUALITY_360P
        } else {
            when (prefs.defaultQuality.lowercase().trim()) {
                "240p", "240" -> StreamQuality.QUALITY_240P
                "360p", "360" -> StreamQuality.QUALITY_360P
                "480p", "480" -> StreamQuality.QUALITY_480P
                "720p", "720" -> StreamQuality.QUALITY_720P
                "1080p", "1080" -> StreamQuality.QUALITY_1080P
                else -> StreamQuality.AUTO
            }
        }
        selectedQuality = saved
        userPickedQuality = true
    }

    fun setQuality(quality: StreamQuality, fromUser: Boolean = true) {
        if (!fromUser && userPickedQuality) return
        selectedQuality = quality
        if (fromUser) {
            userPickedQuality = true
        }
        val mode = qualityModeFor(quality)
        Log.d(QUALITY_TAG, "setQuality $quality mode=$mode fromUser=$fromUser")
        applyQualityJs(mode, fromUser, scheduleRetries = true)
    }

    private fun qualityModeFor(quality: StreamQuality): String = when (quality) {
        StreamQuality.AUTO -> "auto"
        else -> quality.height.toString()
    }

    private fun applyQualityAfterPageLoad() {
        val mode = if (userPickedQuality) qualityModeFor(selectedQuality) else "360"
        val fromUser = userPickedQuality
        Log.d(QUALITY_TAG, "applyQualityAfterPageLoad mode=$mode fromUser=$fromUser")
        applyQualityJs(mode, fromUser, scheduleRetries = true)
    }

    private fun applyQualityJs(mode: String, fromUser: Boolean, scheduleRetries: Boolean) {
        injectQuality(mode, fromUser)
        if (scheduleRetries) {
            val delays = if (fromUser) {
                listOf(400L, 1000L, 2000L, 4000L, 7000L)
            } else {
                listOf(400L, 1200L, 2500L, 5000L)
            }
            delays.forEach { delayMs ->
                postDelayed({
                    if (!fromUser && userPickedQuality) return@postDelayed
                    injectQuality(mode, fromUser)
                }, delayMs)
            }
        }
    }

    fun setAudioLanguage(language: String) {
        val lang = normalizeAudioLanguage(language)
        val session = currentSession
        val w = webView
        if (session == null || w == null) {
            Log.w(TAG, "setAudioLanguage($lang) ignored — no session/webView")
            return
        }

        Log.d(TAG, "setAudioLanguage request=$lang (loaded=$lastLoadedAudioLanguage)")
        preferredAudioLanguage = lang

        if (shouldUseWebView(session.mpdUrl) && lang != lastLoadedAudioLanguage) {
            cancelPendingRunnables()
            playbackStarted = false
            playbackApisInjected = false
            audioLanguageConfirmed = false
            lastLoadedAudioLanguage = lang
            val headers = buildLoadHeaders(session, lang)
            val ua = headers["User-Agent"]?.takeIf { it.isNotBlank() }
                ?: GatewayWebViewHelper.browserUserAgent(context)
            w.settings.userAgentString = ua
            Log.d(TAG, "Reloading gateway for audio=$lang Accept-Language=${headers["Accept-Language"]}")
            w.loadUrl(session.mpdUrl, headers)
            return
        }

        applyAudioLanguageJs(lang, scheduleRetries = true)
    }

    fun release() {
        cancelPendingRunnables()
        pageFinishRunnable?.let { mainHandler.removeCallbacks(it) }
        pageFinishRunnable = null
        webView?.apply {
            stopLoading()
            clearHistory()
            clearCache(true)
            removeJavascriptInterface("ShakaPlayerBridge")
            destroy()
        }
        webView = null
        playbackApisInjected = false
    }

    fun getWebView(): WebView? = webView

    fun refreshSession(newSession: StreamSession) {
        currentSession = newSession
        playbackStarted = false
        playbackApisInjected = false
        preferredAudioLanguage = normalizeAudioLanguage(newSession.preferredAudioLanguage)
        lastLoadedAudioLanguage = preferredAudioLanguage
        val wv = webView ?: return
        val headers = buildLoadHeaders(newSession, preferredAudioLanguage)
        val ua = headers["User-Agent"]?.takeIf { it.isNotBlank() }
            ?: GatewayWebViewHelper.browserUserAgent(context)
        wv.settings.userAgentString = ua
        if (shouldUseWebView(newSession.mpdUrl)) {
            wv.loadUrl(newSession.mpdUrl, headers)
        }
    }

    private fun ensurePlaybackApisInjected() {
        val w = webView ?: return
        if (playbackApisInjected) return
        playbackApisInjected = true
        w.evaluateJavascript(GatewayPlaybackJs.eaMaxOkoaQualityApiScript(), null)
        w.evaluateJavascript(GatewayPlaybackJs.eaMaxAudioLanguageApiScript(), null)
    }

    private fun injectQuality(mode: String, fromUser: Boolean) {
        val w = webView ?: return
        ensurePlaybackApisInjected()
        val safeMode = mode.filter { it.isDigit() || it == 'a' || it == 'u' || it == 't' || it == 'o' }
        w.evaluateJavascript(GatewayPlaybackJs.eaMaxOkoaQualityApiScript(), null)
        w.evaluateJavascript(
            "try{window.__eaMaxPreferredAudioLang='${normalizeAudioLanguage(preferredAudioLanguage)}';" +
                "window.__eaMaxOkoaSetQuality&&window.__eaMaxOkoaSetQuality('$safeMode',${if (fromUser) "true" else "false"});}catch(e){}",
            null,
        )
    }

    private fun applyAudioLanguageJs(language: String, scheduleRetries: Boolean) {
        val w = webView ?: return
        val lang = normalizeAudioLanguage(language)
        if (audioLanguageConfirmed && lang == preferredAudioLanguage) return
        ensurePlaybackApisInjected()
        Log.d(TAG, "applyAudioLanguageJs lang=$lang scheduleRetries=$scheduleRetries")
        w.evaluateJavascript(GatewayPlaybackJs.eaMaxAudioLanguageApiScript(), null)
        w.evaluateJavascript(
            "(function(){" +
                "try{" +
                "window.__eaMaxPreferredAudioLang='$lang';" +
                "if(window.__eaMaxSetAudioLanguage){window.__eaMaxSetAudioLanguage('$lang');}" +
                "}catch(e){}" +
                "})();",
            null,
        )
        if (scheduleRetries) {
            listOf(800L, 2000L, 4000L, 7000L).forEach { delayMs ->
                postDelayed({
                    if (audioLanguageConfirmed) return@postDelayed
                    applyAudioLanguageJs(lang, scheduleRetries = false)
                }, delayMs)
            }
        }
    }

    private fun postDelayed(block: () -> Unit, delayMs: Long) {
        val r = Runnable { block() }
        pendingRunnables.add(r)
        mainHandler.postDelayed(r, delayMs)
    }

    private fun cancelPendingRunnables() {
        pendingRunnables.forEach { mainHandler.removeCallbacks(it) }
        pendingRunnables.clear()
    }

    private fun normalizeAudioLanguage(raw: String): String {
        val v = raw.trim().lowercase()
        return if (v == "en" || v.startsWith("en-") || v == "eng") "en" else "sw"
    }
}

class WebViewJsInterface(
    private val onPlaybackStateChanged: (PlaybackState) -> Unit,
    private val onError: (String) -> Unit,
    private val onAudioProbe: (wanted: String, applied: Boolean) -> Unit = { _, _ -> },
    private val onQualityProbe: (wanted: String, maxH: Int, activeH: Int, applied: Boolean) -> Unit =
        { _, _, _, _ -> },
) {
    @android.webkit.JavascriptInterface
    fun onPlaybackStarted() { onPlaybackStateChanged(PlaybackState.PLAYING) }

    @android.webkit.JavascriptInterface
    fun onPlaybackPaused() { onPlaybackStateChanged(PlaybackState.PAUSED) }

    @android.webkit.JavascriptInterface
    fun onPlaybackTick(seconds: Int) {}

    @android.webkit.JavascriptInterface
    fun onPlaybackError(errorMessage: String) {
        onError("WebView Playback Error: $errorMessage")
    }

    @android.webkit.JavascriptInterface
    fun onPlaybackEnded() { onPlaybackStateChanged(PlaybackState.ENDED) }

    @android.webkit.JavascriptInterface
    fun onAudioLanguageProbe(json: String) {
        Log.d("EaMaxAudio", "probe: $json")
        try {
            val wanted = Regex(""""wanted"\s*:\s*"([^"]+)"""").find(json)?.groupValues?.get(1) ?: ""
            val applied = """"applied"\s*:\s*true""".toRegex().containsMatchIn(json)
            onAudioProbe(wanted, applied)
        } catch (_: Exception) { }
    }

    @android.webkit.JavascriptInterface
    fun onQualityProbe(json: String) {
        Log.d("EaMaxQuality", "probe: $json")
        try {
            fun num(key: String) =
                Regex(""""$key"\s*:\s*(\d+)""").find(json)?.groupValues?.get(1)?.toIntOrNull() ?: 0
            val wanted = Regex(""""wanted"\s*:\s*"([^"]+)"""").find(json)?.groupValues?.get(1) ?: ""
            val applied = """"applied"\s*:\s*true""".toRegex().containsMatchIn(json)
            onQualityProbe(wanted, num("maxH"), num("activeH"), applied)
        } catch (_: Exception) { }
    }
}
