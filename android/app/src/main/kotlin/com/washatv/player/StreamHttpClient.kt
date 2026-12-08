package com.washatv.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.ConnectionPool
import okhttp3.Dispatcher
import okhttp3.OkHttpClient
import java.io.File
import java.util.concurrent.TimeUnit

/** OkHttp stack with disk cache so playback stores segments without caching live playlists. */
@OptIn(UnstableApi::class)
object StreamHttpClient {
    private const val CONNECT_TIMEOUT_SEC = 8L
    private const val READ_TIMEOUT_SEC = 12L
    private const val WRITE_TIMEOUT_SEC = 10L
    private const val MAX_CACHE_SIZE = 150L * 1024L * 1024L // 150MB media cache

    private var simpleCache: SimpleCache? = null

    val okHttpClient: OkHttpClient by lazy {
        val dispatcher = Dispatcher().apply {
            maxRequests = 32
            maxRequestsPerHost = 12
        }
        OkHttpClient.Builder()
            .dispatcher(dispatcher)
            .connectionPool(ConnectionPool(16, 5, TimeUnit.MINUTES))
            .connectTimeout(CONNECT_TIMEOUT_SEC, TimeUnit.SECONDS)
            .readTimeout(READ_TIMEOUT_SEC, TimeUnit.SECONDS)
            .writeTimeout(WRITE_TIMEOUT_SEC, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }

    @Synchronized
    fun getCache(context: Context): SimpleCache {
        val existing = simpleCache
        if (existing != null) return existing
        val cacheDir = File(context.cacheDir, "exoplayer_media_cache")
        val evictor = LeastRecentlyUsedCacheEvictor(MAX_CACHE_SIZE)
        val databaseProvider = StandaloneDatabaseProvider(context)
        val cache = SimpleCache(cacheDir, evictor, databaseProvider)
        simpleCache = cache
        return cache
    }

    private val hopByHop = setOf(
        "connection",
        "keep-alive",
        "proxy-connection",
        "transfer-encoding",
        "upgrade",
    )

    fun dataSourceFactory(headers: Map<String, String>): HttpDataSource.Factory {
        val userAgent = headers.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }
            ?.value
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: PlaybackHttpHeaders.USER_AGENT
        val sanitized = LinkedHashMap<String, String>()
        for ((k, v) in headers) {
            val lower = k.lowercase()
            // User-Agent is set via setUserAgent(); hop-by-hop headers break HTTP/2 CDNs.
            if (lower == "user-agent" || lower in hopByHop) continue
            if (v.isNotBlank()) sanitized[k] = v
        }
        return OkHttpDataSource.Factory(okHttpClient)
            .setUserAgent(userAgent)
            .setDefaultRequestProperties(sanitized)
    }

    fun cachedDataSourceFactory(context: Context, headers: Map<String, String>): DataSource.Factory {
        val httpFactory = dataSourceFactory(headers)
        val cache = getCache(context)
        val cacheDataSourceFactory = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(httpFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

        return DataSource.Factory {
            val cacheSource = cacheDataSourceFactory.createDataSource()
            val upstreamSource = httpFactory.createDataSource()

            object : DataSource {
                private var activeSource: DataSource = upstreamSource

                override fun addTransferListener(transferListener: TransferListener) {
                    cacheSource.addTransferListener(transferListener)
                    upstreamSource.addTransferListener(transferListener)
                }

                override fun open(dataSpec: DataSpec): Long {
                    val uriStr = dataSpec.uri.toString().lowercase()
                    val path = dataSpec.uri.path?.lowercase().orEmpty()
                    // Never cache live playlists, manifests, or proxy playlist slots.
                    val hasSegmentExt = path.endsWith(".ts") ||
                        path.endsWith(".m4s") ||
                        path.endsWith(".m4v") ||
                        path.endsWith(".m4a") ||
                        path.endsWith(".mp4") ||
                        path.endsWith(".cmfv") ||
                        path.endsWith(".cmfa") ||
                        path.endsWith(".aac") ||
                        path.endsWith(".key")
                    val isPlaylistOrManifest = uriStr.contains(".m3u8") ||
                        uriStr.contains(".mpd") ||
                        uriStr.contains("t=m3u8") ||
                        uriStr.contains("/live/") ||
                        uriStr.contains("playlist") ||
                        uriStr.contains("manifest") ||
                        uriStr.contains("/api/channels/") ||
                        uriStr.contains("/api/playback/relay") ||
                        (uriStr.contains("/api/playback/m/") && !hasSegmentExt) ||
                        path.endsWith(".m3u8") ||
                        path.endsWith(".m3u") ||
                        path.endsWith(".mpd")

                    activeSource = if (isPlaylistOrManifest || !hasSegmentExt) {
                        upstreamSource
                    } else {
                        cacheSource
                    }
                    return activeSource.open(dataSpec)
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    return activeSource.read(buffer, offset, length)
                }

                override fun getUri(): Uri? {
                    return activeSource.uri
                }

                override fun getResponseHeaders(): Map<String, List<String>> {
                    return activeSource.responseHeaders
                }

                override fun close() {
                    activeSource.close()
                }
            }
        }
    }
}
