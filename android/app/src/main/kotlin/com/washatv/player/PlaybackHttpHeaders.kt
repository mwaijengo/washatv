package com.washatv.player

import android.net.Uri

/** Mirrors Dart [playback_http_headers.dart]. */
object PlaybackHttpHeaders {
    const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.6723.107 Mobile Safari/537.36"

    /** `/api/channels/{id}/play.*` accepts this user agent and nothing else. */
    const val EXO_PLAYER_USER_AGENT = "ExoPlayer"

    /** Gateways authorize embed pages via `X-Requested-With`. */
    private const val APP_PACKAGE = "com.washatv"

    private val apiPlayUrl = Regex(
        """/api/channels/[^/?#]+/play\.(mpd|m3u8|mp4)(\?|#|$)""",
        RegexOption.IGNORE_CASE,
    )
    private val bareIpv4 = Regex("""^\d{1,3}(?:\.\d{1,3}){3}$""")

    private val browserOnlyHeaders = setOf(
        "sec-fetch-dest",
        "sec-fetch-mode",
        "sec-fetch-site",
        "sec-fetch-user",
        "upgrade-insecure-requests",
        "sec-ch-ua",
        "sec-ch-ua-mobile",
        "sec-ch-ua-platform",
    )

    /** Hop-by-hop headers are forbidden on HTTP/2 (RFC 9113) and cause mid-stream RST_STREAM. */
    private val hopByHopHeaders = setOf(
        "connection",
        "keep-alive",
        "proxy-connection",
        "transfer-encoding",
        "upgrade",
    )

    private val iptvPortPath = Regex(
        """^https?://[^/]+:\d{2,5}/(live|stream|play|hls|iptv|channel|ch)/""",
        RegexOption.IGNORE_CASE,
    )
    private val iptvPortTriple = Regex(
        """^https?://[^/]+:\d{2,5}/[^/]+/[^/]+/[^/?#]+$""",
        RegexOption.IGNORE_CASE,
    )
    private val iptvHostPath = Regex(
        """^https?://[^/]+/(live|stream|play|hls|iptv|channel|ch)/[^/?#]+""",
        RegexOption.IGNORE_CASE,
    )

    fun isApiPlayUrl(rawUrl: String): Boolean = apiPlayUrl.containsMatchIn(rawUrl.trim())

    fun isDirectMediaUrl(rawUrl: String): Boolean {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return false
        if (trimmed.contains(".php", ignoreCase = true)) return false
        if (CdnTokenHeaders.isTokenizedCdnUrl(trimmed)) return false
        val uri = runCatching { Uri.parse(trimmed) }.getOrNull() ?: return false
        val path = uri.path?.lowercase().orEmpty()
        if (path.endsWith(".m3u8") ||
            path.endsWith(".m3u") ||
            path.endsWith(".mpd") ||
            path.endsWith(".mp4") ||
            path.endsWith(".m4v") ||
            path.endsWith(".ts") ||
            path.endsWith(".mkv") ||
            path.endsWith(".webm")
        ) {
            return true
        }
        if (isLikelyIptvLiveUrl(trimmed)) return true
        val scheme = uri.scheme?.lowercase().orEmpty()
        if (scheme == "http" && !isDocumentPath(path)) return true
        return false
    }

    fun defaultsForUrl(rawUrl: String): Map<String, String> {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return emptyMap()
        val uri = runCatching { Uri.parse(trimmed) }.getOrNull() ?: return emptyMap()
        if (uri.scheme.isNullOrBlank() || uri.host.isNullOrBlank()) return emptyMap()
        if (!uri.scheme.equals("http", ignoreCase = true) &&
            !uri.scheme.equals("https", ignoreCase = true)
        ) {
            return emptyMap()
        }

        val port = when (uri.port) {
            -1, 80, 443 -> ""
            else -> ":${uri.port}"
        }

        if (isApiPlayUrl(trimmed)) {
            return linkedMapOf(
                "User-Agent" to EXO_PLAYER_USER_AGENT,
                "Accept" to "*/*",
            )
        }

        if (isDirectMediaUrl(trimmed)) {
            val headers = linkedMapOf(
                "User-Agent" to USER_AGENT,
                "Accept" to "*/*",
                "Accept-Language" to "en-US,en;q=0.9,sw;q=0.8",
            )
            val host = uri.host.orEmpty()
            // Bare-IP IPTV panels answer 403 unless the request names their own origin.
            if (isBareIp(host)) {
                val ipOrigin = "${uri.scheme}://$host$port"
                headers["Referer"] = "$ipOrigin/"
                headers["Origin"] = ipOrigin
            }
            return headers
        }

        val cdnOrigin = "${uri.scheme}://${uri.host}$port"
        val tokenPair = CdnTokenHeaders.refererOriginForUrl(trimmed)
        val referer = tokenPair?.first ?: "$cdnOrigin/"
        val origin = tokenPair?.second ?: cdnOrigin

        val headers = linkedMapOf(
            "Referer" to referer,
            "Origin" to origin,
            "User-Agent" to USER_AGENT,
            "Accept-Language" to "en-US,en;q=0.9,sw;q=0.8",
            "Accept" to
                "text/html,application/xhtml+xml,application/xml;q=0.9," +
                "application/dash+xml,application/vnd.apple.mpegurl;q=0.8,*/*;q=0.7",
        )
        if (isGatewayPage(trimmed)) headers["X-Requested-With"] = APP_PACKAGE
        return headers
    }

    fun merge(sessionHeaders: Map<String, String>, streamUrl: String): LinkedHashMap<String, String> {
        val merged = LinkedHashMap<String, String>()
        if (isApiPlayUrl(streamUrl)) {
            merged["User-Agent"] = EXO_PLAYER_USER_AGENT
            merged["Accept"] = "*/*"
            return merged
        }
        fun putHeader(rawName: String, rawValue: String) {
            val name = canonicalName(rawName.trim())
            val value = rawValue.trim()
            if (name.isEmpty() || value.isEmpty()) return
            merged.keys.firstOrNull { it.equals(name, ignoreCase = true) }?.let(merged::remove)
            merged[name] = value
        }
        defaultsForUrl(streamUrl).forEach(::putHeader)
        sessionHeaders.forEach(::putHeader)
        if (isGatewayPage(streamUrl)) putHeader("X-Requested-With", APP_PACKAGE)
        if (isDirectMediaUrl(streamUrl)) {
            val drop = merged.keys.filter { it.lowercase() in browserOnlyHeaders }
            drop.forEach { merged.remove(it) }
            val host = runCatching { Uri.parse(streamUrl.trim()).host }.getOrNull()
                ?.lowercase()
                .orEmpty()
            if (host.isNotEmpty() && !isBareIp(host)) {
                val originKey = merged.keys.firstOrNull { it.equals("Origin", ignoreCase = true) }
                val refererKey = merged.keys.firstOrNull { it.equals("Referer", ignoreCase = true) }
                val hasExplicitOrigin = sessionHeaders.keys.any { it.equals("Origin", ignoreCase = true) }
                val hasExplicitReferer = sessionHeaders.keys.any { it.equals("Referer", ignoreCase = true) }
                if (!hasExplicitOrigin && originKey != null && merged[originKey].orEmpty().lowercase().contains(host)) {
                    merged.remove(originKey)
                }
                if (!hasExplicitReferer && refererKey != null && merged[refererKey].orEmpty().lowercase().contains(host)) {
                    merged.remove(refererKey)
                }
            }
            merged["Accept"] = "*/*"
        }
        // Explicit admin/API headers win, except the gateway package marker.
        sessionHeaders.forEach(::putHeader)
        merged.keys.filter { it.lowercase() in hopByHopHeaders }.forEach(merged::remove)
        if (isGatewayPage(streamUrl)) putHeader("X-Requested-With", APP_PACKAGE)
        putHeader("User-Agent", merged["User-Agent"] ?: USER_AGENT)
        return merged
    }

    /**
     * Headers safe for media playlist and segment GETs.
     * Strips DRM license-only `nv-authorizations`, hop-by-hop headers, and
     * gateway-only `X-Requested-With` on non-PHP media URLs.
     */
    fun mediaOnly(headers: Map<String, String>, streamUrl: String): LinkedHashMap<String, String> {
        val php = streamUrl.substringBefore('?').substringBefore('#').lowercase().endsWith(".php")
        val out = LinkedHashMap<String, String>()
        for ((k, v) in headers) {
            val lower = k.lowercase()
            if (lower in hopByHopHeaders) continue
            if (lower == "nv-authorizations") continue
            if (!php && lower == "x-requested-with") continue
            out[k] = v
        }
        return out
    }

    private fun isGatewayPage(url: String): Boolean {
        val lower = url.lowercase()
        return lower.contains(".php") ||
            lower.contains(".html") ||
            lower.contains(".htm") ||
            lower.contains("/embed/") ||
            lower.contains("/gateway/") ||
            lower.contains("/player/") ||
            lower.contains("/play/")
    }

    private fun isLikelyIptvLiveUrl(url: String): Boolean {
        val base = url.split('#').first()
        return iptvPortPath.containsMatchIn(base) ||
            iptvPortTriple.containsMatchIn(base) ||
            iptvHostPath.containsMatchIn(base)
    }

    private fun isDocumentPath(path: String): Boolean {
        return path.endsWith(".html") ||
            path.endsWith(".htm") ||
            path.endsWith(".asp") ||
            path.endsWith(".aspx") ||
            path.endsWith(".cgi") ||
            path.endsWith(".jsp")
    }

    private fun isBareIp(host: String): Boolean {
        if (!bareIpv4.matches(host)) return false
        return host.split('.').all { part -> part.toIntOrNull()?.let { it in 0..255 } == true }
    }

    private fun canonicalName(name: String): String = when (name.lowercase()) {
        "referer" -> "Referer"
        "origin" -> "Origin"
        "user-agent" -> "User-Agent"
        "accept" -> "Accept"
        "accept-language" -> "Accept-Language"
        "authorization" -> "Authorization"
        "nv-authorizations" -> "nv-authorizations"
        "content-type" -> "Content-Type"
        "connection" -> "Connection"
        "x-requested-with" -> "X-Requested-With"
        else -> name
    }
}
