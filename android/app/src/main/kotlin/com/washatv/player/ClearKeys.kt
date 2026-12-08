package com.washatv.player

import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject

/**
 * Turns the clear-key text the playback API sends into a ClearKey license
 * document. Accepts `kid:key`, `kid,key`, several pairs joined by `;` or `|`,
 * and `{"keys":[{"kid":..,"k":..}]}` / `[{"kid":..,"k":..}]` JSON. Values may be
 * hex or base64.
 */
object ClearKeys {
    private val hexPattern = Regex("^[0-9a-fA-F]+$")

    fun license(raw: String): ByteArray? {
        val pairs = parse(raw)
        if (pairs.isEmpty()) return null
        val keys = JSONArray()
        pairs.forEach { (kid, key) ->
            keys.put(JSONObject().put("kty", "oct").put("kid", kid).put("k", key))
        }
        return JSONObject()
            .put("keys", keys)
            .put("type", "temporary")
            .toString()
            .toByteArray(Charsets.UTF_8)
    }

    private fun parse(raw: String): List<Pair<String, String>> {
        val text = raw.trim()
        if (text.isEmpty()) return emptyList()
        if (text.startsWith("{") || text.startsWith("[")) {
            parseJson(text)?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        if (text.contains(';') || text.contains('|')) {
            val pairs = text.split(';', '|').mapNotNull { parsePair(it) }
            if (pairs.isNotEmpty()) return pairs
        }
        return listOfNotNull(parsePair(text))
    }

    private fun parseJson(text: String): List<Pair<String, String>>? {
        return try {
            val items = if (text.startsWith("{")) {
                val obj = JSONObject(text)
                obj.optJSONArray("keys") ?: JSONArray().put(obj)
            } else {
                JSONArray(text)
            }
            (0 until items.length()).mapNotNull { index ->
                val item = items.optJSONObject(index) ?: return@mapNotNull null
                build(item.optString("kid"), item.optString("k"))
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun parsePair(raw: String): Pair<String, String>? {
        val text = raw.trim()
        if (text.isEmpty()) return null
        val (kid, key) = when {
            text.contains(':') -> text.split(':', limit = 2).map { it.trim() }
            text.contains(',') -> text.split(',', limit = 2).map { it.trim() }
            else -> listOf(text, text)
        }.let { it.getOrElse(0) { "" } to it.getOrElse(1) { "" } }
        return build(kid, key)
    }

    private fun build(rawKid: String, rawKey: String): Pair<String, String>? {
        val kid = bytesOf(rawKid.trim().trim('"', '\''), isKid = true) ?: return null
        val key = bytesOf(rawKey.trim().trim('"', '\''), isKid = false) ?: return null
        return encode(kid) to encode(key)
    }

    private fun bytesOf(value: String, isKid: Boolean): ByteArray? {
        if (value.isEmpty()) return null
        val compact = value.replace("-", "")
        val hexLike = hexPattern.matches(compact) &&
            (if (isKid) compact.length == 32 else compact.length >= 32)
        return if (hexLike) hexBytes(compact) else base64Bytes(value)
    }

    private fun hexBytes(hex: String): ByteArray? {
        if (hex.length < 2 || hex.length % 2 != 0) return null
        return ByteArray(hex.length / 2) { i ->
            hex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }

    private fun base64Bytes(value: String): ByteArray? {
        val normalized = value.replace('-', '+').replace('_', '/').trimEnd('=')
        val padded = when (normalized.length % 4) {
            2 -> "$normalized=="
            3 -> "$normalized="
            0 -> normalized
            else -> return null
        }
        return try {
            Base64.decode(padded, Base64.DEFAULT)
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private fun encode(bytes: ByteArray): String =
        Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
}
