package com.washatv.player

import android.net.Uri
import android.util.Log
import com.washatv.domain.model.DrmType
import com.washatv.safeUrlForLogs
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Resolves PHP/embed gateway pages (e.g. sokamax embed.php) into a direct
 * DASH/HLS URL + optional Widevine license so ExoPlayer can play them.
 *
 * WebView Shaka+EME often fails on Android (esp. emulators) with Shaka 4032
 * even though the gateway API returns a valid Widevine stream.
 */
object GatewayEmbedResolver {
    private const val TAG = "GatewayEmbed"

    data class Resolved(
        val streamUrl: String,
        val licenseUrl: String = "",
        val authToken: String = "",
        val clearKeyHex: String = "",
        val drmType: DrmType = DrmType.NONE,
        val referer: String = "",
        val origin: String = "",
    )

    private data class CacheEntry(val atMs: Long, val value: Resolved?)

    private val cache = ConcurrentHashMap<String, CacheEntry>()
    private const val SUCCESS_TTL_MS = 120_000L
    private const val FAILURE_TTL_MS = 12_000L

    fun resolve(gatewayUrl: String): Resolved? {
        val url = gatewayUrl.trim()
        if (url.isEmpty()) return null
        val cached = cache[url]
        if (cached != null) {
            val ttl = if (cached.value != null) SUCCESS_TTL_MS else FAILURE_TTL_MS
            if (System.currentTimeMillis() - cached.atMs < ttl) return cached.value
        }
        val resolved = resolveUncached(url)
        cache[url] = CacheEntry(System.currentTimeMillis(), resolved)
        return resolved
    }

    private fun resolveUncached(url: String, allowSibling: Boolean = true): Resolved? {
        val client = newClient()
        val headers = PlaybackHttpHeaders.merge(emptyMap(), url).toMutableMap()
        headers["X-Requested-With"] = "com.washatv"

        // Warm cookies / app gate (X-Requested-With) on the embed page.
        val page = fetchPage(client, url, headers) ?: return siblingOrNull(url, allowSibling)
        val pageUrl = page.finalUrl.ifBlank { url }
        val pageHtml = page.body
        if (pageHtml.contains("App Haijatambuliwa", ignoreCase = true)) {
            Log.w(TAG, "gateway blocked app recognition url=${safeUrlForLogs(pageUrl)}")
            return siblingOrNull(pageUrl, allowSibling)
        }

        parsePayload(client, pageHtml, pageUrl)?.let { return it }
        fetchChannelJson(client, pageUrl, pageHtml)?.let { return it }

        val apiUrl = findApiUrl(pageUrl, pageHtml) ?: return siblingOrNull(pageUrl, allowSibling)
        Log.i(TAG, "api=${safeUrlForLogs(apiUrl)}")

        val apiHeaders = LinkedHashMap(headers).apply {
            put("Accept", "application/json")
            put("X-Requested-With", "com.washatv")
        }
        val apiBody = fetchText(client, apiUrl, apiHeaders) ?: return siblingOrNull(url, allowSibling)
        return parsePayload(client, apiBody, url) ?: siblingOrNull(url, allowSibling)
    }

    /** nur v1 HTML often fails Widevine; the /v2/ sibling returns ClearKey. */
    private fun siblingOrNull(url: String, allowSibling: Boolean): Resolved? {
        if (!allowSibling || !url.contains("/v1/")) return null
        val v2 = url.replaceFirst("/v1/", "/v2/")
        if (v2 == url) return null
        Log.i(TAG, "clearkey sibling=${safeUrlForLogs(v2)}")
        return resolveUncached(v2, allowSibling = false)
    }

    private fun parsePayload(client: OkHttpClient, body: String, gatewayUrl: String): Resolved? {
        val trimmed = body.trim()
        if (trimmed.startsWith("{") || trimmed.startsWith("[")) {
            parseApiJson(trimmed, gatewayUrl)?.let { return it }
        }
        parseBootstrap(client, body, gatewayUrl)?.let { return it }
        return parseStreamUrlAssignment(body, gatewayUrl)
            ?: extractEmbeddedMedia(body, gatewayUrl)
    }

    /**
     * nur / mpilali `player.php?channel=N` is JSON (`stream_url` + `clear_key`)
     * when the client asks for JSON. The HTML page is only the WebView fallback.
     */
    private fun fetchChannelJson(client: OkHttpClient, pageUrl: String, html: String): Resolved? {
        val candidates = LinkedHashSet<String>()
        val page = Uri.parse(pageUrl)
        if (page.path.orEmpty().contains("player.php", ignoreCase = true) &&
            !page.getQueryParameter("channel").isNullOrBlank()
        ) {
            candidates += pageUrl
        }
        Regex(
            """(?:https?:)?[^"'\\\s>]*player\.php\?channel=\d+[^"'\\\s>]*""",
            RegexOption.IGNORE_CASE,
        ).findAll(html).forEach { match ->
            val raw = match.value.trim().trim('"', '\'')
            if (raw.isNotEmpty()) candidates += absolutize(pageUrl, unescapeJsonUrl(raw))
        }
        if (candidates.isEmpty()) return null
        for (api in candidates) {
            Log.i(TAG, "channel json=${safeUrlForLogs(api)}")
            val headers = PlaybackHttpHeaders.merge(emptyMap(), api).toMutableMap()
            headers["Accept"] = "application/json, text/plain, */*"
            headers["X-Requested-With"] = "com.washatv"
            val body = fetchText(client, api, headers) ?: continue
            parseApiJson(body, pageUrl)?.let { return it }
            extractEmbeddedMedia(body, pageUrl)?.let { return it }
        }
        return null
    }

    private fun extractEmbeddedMedia(html: String, gatewayUrl: String): Resolved? {
        val clearKey = Regex(
            """["'](?:clear_?key|drmClearKey|drm_clear_key|clearKeyHex)["']\s*:\s*["']([^"']+)["']""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.groupValues?.getOrNull(1)?.trim().orEmpty()
            .ifEmpty { clearKeysMapPayload(html) }
        val mpd = Regex(
            """https?:\\?/\\?/[^"'\\\s>]+\.mpd(?:\?[^"'\\\s>]*)?""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.value?.let(::unescapeJsonUrl).orEmpty()
        if (mpd.isEmpty() || clearKey.isEmpty()) return null
        val base = Uri.parse(gatewayUrl)
        val origin = "${base.scheme}://${base.authority}"
        return Resolved(
            streamUrl = mpd,
            clearKeyHex = clearKey,
            drmType = DrmType.CLEARKEY,
            referer = "$origin/",
            origin = origin,
        )
    }

    private fun clearKeysMapPayload(html: String): String {
        val raw = Regex(
            """clearKeys\s*:\s*(\{[^}]+\})""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.groupValues?.getOrNull(1)?.trim().orEmpty()
        if (raw.isEmpty()) return ""
        return try {
            val obj = JSONObject(raw)
            val parts = mutableListOf<String>()
            val names = obj.keys()
            while (names.hasNext()) {
                val kid = names.next()
                val key = obj.optString(kid).trim()
                if (kid.isNotBlank() && key.isNotBlank()) parts += "$kid:$key"
            }
            parts.joinToString(";")
        } catch (_: Exception) {
            ""
        }
    }

    private fun parseApiJson(body: String, gatewayUrl: String): Resolved? {
        return try {
            val json = JSONObject(body)
            val hasStream = json.has("mpdPath") ||
                json.has("mpd_path") ||
                json.has("stream_url") ||
                json.has("streamUrl") ||
                json.has("url")
            if (json.optBoolean("success", true).not() && !hasStream) {
                Log.w(TAG, "api error=${json.optString("error")}")
                return null
            }
            val mpd = json.optString("mpdPath").trim()
                .ifEmpty { json.optString("mpd_path").trim() }
                .ifEmpty { json.optString("stream_url").trim() }
                .ifEmpty { json.optString("streamUrl").trim() }
                .ifEmpty { json.optString("url").trim() }
            if (mpd.isEmpty() || !mpd.startsWith("http")) {
                Log.w(TAG, "api missing stream url")
                return null
            }
            val license = json.optString("licenseUrl").trim()
                .ifEmpty { json.optString("license_url").trim() }
            val auth = json.optString("authXmlToken").trim()
                .ifEmpty { json.optString("authToken").trim() }
                .ifEmpty { json.optString("nv-authorizations").trim() }
            val clearKey = clearKeyPayload(json)
            val drmRaw = json.optString("drmType", json.optString("drm_type", "none"))
                .trim()
                .lowercase()
            val drm = when {
                clearKey.isNotEmpty() ||
                    drmRaw.contains("clearkey") ||
                    drmRaw.contains("clear_key") -> DrmType.CLEARKEY
                drmRaw.contains("widevine") || license.isNotEmpty() -> DrmType.WIDEVINE
                else -> DrmType.NONE
            }
            val base = Uri.parse(gatewayUrl)
            val origin = "${base.scheme}://${base.authority}"
            Resolved(
                streamUrl = mpd,
                licenseUrl = if (drm == DrmType.CLEARKEY) "" else license,
                authToken = if (drm == DrmType.CLEARKEY) "" else auth,
                clearKeyHex = clearKey,
                drmType = when {
                    drm == DrmType.CLEARKEY && clearKey.isEmpty() -> DrmType.NONE
                    drm == DrmType.WIDEVINE && license.isEmpty() -> DrmType.NONE
                    else -> drm
                },
                referer = "$origin/",
                origin = origin,
            )
        } catch (e: Exception) {
            Log.w(TAG, "api parse failed: ${e.message}")
            null
        }
    }

    private fun clearKeyPayload(json: JSONObject): String {
        for (key in listOf(
            "clear_key",
            "clearKey",
            "drmClearKey",
            "drm_clear_key",
            "clearKeyHex",
            "clear_keys",
        )) {
            when (val raw = json.opt(key)) {
                is String -> if (raw.trim().isNotEmpty()) return raw.trim()
                is JSONObject -> return raw.toString()
                is org.json.JSONArray -> return JSONObject().put("keys", raw).toString()
            }
        }
        json.optJSONArray("keys")?.let { return JSONObject().put("keys", it).toString() }
        return ""
    }

    private fun parseBootstrap(client: OkHttpClient, html: String, gatewayUrl: String): Resolved? {
        val raw = extractJsObject(html, "__PLAYBACK_BOOTSTRAP__") ?: return null
        parseApiJson(raw, gatewayUrl)?.let { return it }
        val api = Regex(
            """__API_URL__\s*=\s*["']([^"']+)["']""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.groupValues?.getOrNull(1)?.trim().orEmpty()
        if (api.isEmpty()) return null
        val apiUrl = absolutize(gatewayUrl, unescapeJsonUrl(api))
        val headers = PlaybackHttpHeaders.merge(emptyMap(), apiUrl).toMutableMap()
        headers["Accept"] = "application/json"
        headers["X-Requested-With"] = "com.washatv"
        val body = fetchText(client, apiUrl, headers) ?: return null
        return parseApiJson(body, gatewayUrl)
    }

    private fun parseStreamUrlAssignment(html: String, gatewayUrl: String): Resolved? {
        val raw = Regex(
            """streamUrl\s*=\s*["'](https?://[^"']+)["']""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.groupValues?.getOrNull(1)?.trim().orEmpty()
        if (raw.isEmpty()) return null
        val streamUrl = unescapeJsonUrl(raw)
        val base = Uri.parse(gatewayUrl)
        val origin = "${base.scheme}://${base.authority}"
        return Resolved(
            streamUrl = streamUrl,
            referer = "$origin/",
            origin = origin,
        )
    }

    private fun extractJsObject(source: String, name: String): String? {
        val marker = source.indexOf(name)
        if (marker < 0) return null
        val start = source.indexOf('{', marker)
        if (start < 0) return null
        var depth = 0
        var inString = false
        var escaped = false
        for (i in start until source.length) {
            val c = source[i]
            if (inString) {
                if (escaped) {
                    escaped = false
                } else if (c == '\\') {
                    escaped = true
                } else if (c == '"') {
                    inString = false
                }
                continue
            }
            when (c) {
                '"' -> inString = true
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth == 0) return source.substring(start, i + 1)
                }
            }
        }
        return null
    }

    private fun findApiUrl(gatewayUrl: String, html: String): String? {
        // Inline player script: API_URL = "player.php?app=…&key=…&api=1"
        val inline = Regex(
            """API_URL\s*=\s*["']([^"']+)["']""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.groupValues?.getOrNull(1)?.trim().orEmpty()
        if (inline.isNotEmpty()) {
            return absolutize(gatewayUrl, unescapeJsonUrl(inline))
        }

        val base = Uri.parse(gatewayUrl)
        val path = base.path.orEmpty().lowercase()
        if (path.contains("embed.php") || path.contains("player.php")) {
            val channel = base.getQueryParameter("channel").orEmpty()
            if (channel.isNotEmpty()) return gatewayUrl
            val app = base.getQueryParameter("app").orEmpty()
            val key = base.getQueryParameter("key").orEmpty()
            if (app.isNotEmpty() && key.isNotEmpty()) {
                return base.buildUpon()
                    .path(base.path!!.replace(Regex("""(?i)embed\.php"""), "player.php"))
                    .clearQuery()
                    .appendQueryParameter("app", app)
                    .appendQueryParameter("key", key)
                    .appendQueryParameter("api", "1")
                    .appendQueryParameter("t", System.currentTimeMillis().toString())
                    .build()
                    .toString()
            }
        }

        // Relative player.php links in the page.
        val href = Regex(
            """(?:href|src)=["']([^"']*player\.php\?[^"']+)["']""",
            RegexOption.IGNORE_CASE,
        ).find(html)?.groupValues?.getOrNull(1)?.trim().orEmpty()
        if (href.isNotEmpty()) {
            val abs = absolutize(gatewayUrl, href)
            if (abs.contains("channel=") || abs.contains("api=")) return abs
            return Uri.parse(abs).buildUpon()
                .appendQueryParameter("api", "1")
                .appendQueryParameter("t", System.currentTimeMillis().toString())
                .build()
                .toString()
        }
        return null
    }

    private fun unescapeJsonUrl(raw: String): String =
        raw.replace("\\u0026", "&").replace("\\/", "/")

    private fun absolutize(baseUrl: String, maybeRelative: String): String {
        val t = maybeRelative.trim()
        if (t.startsWith("http://") || t.startsWith("https://")) return t
        val base = Uri.parse(baseUrl)
        return if (t.startsWith("/")) {
            "${base.scheme}://${base.authority}$t"
        } else {
            val parent = base.path?.substringBeforeLast('/') ?: ""
            "${base.scheme}://${base.authority}$parent/$t"
        }
    }

    private data class Fetched(val finalUrl: String, val body: String)

    private fun fetchText(
        client: OkHttpClient,
        url: String,
        headers: Map<String, String>,
    ): String? = fetchPage(client, url, headers)?.body

    private fun fetchPage(
        client: OkHttpClient,
        url: String,
        headers: Map<String, String>,
    ): Fetched? {
        return try {
            val req = Request.Builder().url(url).get()
            headers.forEach { (k, v) -> req.header(k, v) }
            if (headers.keys.none { it.equals("User-Agent", ignoreCase = true) }) {
                req.header("User-Agent", OrizonStreamClient.USER_AGENT)
            }
            client.newCall(req.build()).execute().use { resp ->
                if (!resp.isSuccessful) {
                    Log.w(TAG, "HTTP ${resp.code} url=${safeUrlForLogs(url)}")
                    return null
                }
                val body = resp.body?.string() ?: return null
                Fetched(resp.request.url.toString(), body)
            }
        } catch (e: Exception) {
            Log.w(TAG, "fetch failed url=${safeUrlForLogs(url)}: ${e.message}")
            null
        }
    }

    private fun newClient(): OkHttpClient {
        val jar = object : CookieJar {
            private val store = ConcurrentHashMap<String, List<Cookie>>()
            override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
                store[url.host] = cookies
            }
            override fun loadForRequest(url: HttpUrl): List<Cookie> =
                store[url.host].orEmpty()
        }
        return OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(20, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .cookieJar(jar)
            .build()
    }
}
