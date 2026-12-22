package com.thiagoperea.quotadeck

import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder
import java.time.Instant
import java.util.Base64
import java.util.zip.GZIPInputStream
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Protocolo v1 (`docs/celular.md`). Só JVM, para testar fora do aparelho. */
const val PROTOCOL_VERSION = 1

class UnsupportedVersionException : Exception()

class Pairing(val server: String, val topic: String, val key: ByteArray) {
    val latestUrl get() = "$server/$topic/json?poll=1&since=latest"
    val host: String get() = URI(server).host

    companion object {
        private val topicPattern = Regex("qdeck-[0-9a-f]{32}")

        fun parse(text: String): Pairing {
            val uri = URI(text.trim())
            require(uri.scheme == "quotadeck" && uri.host == "pair") { "outro tipo de código" }
            val query = uri.rawQuery.orEmpty().split('&').associate {
                it.substringBefore('=') to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
            }
            if (query["v"] != "$PROTOCOL_VERSION") throw UnsupportedVersionException()
            val server = query["s"].orEmpty().trimEnd('/')
            val serverUri = URI(server)
            val topic = query["t"].orEmpty()
            val key = Base64.getUrlDecoder().decode(query["k"].orEmpty())
            require(
                serverUri.scheme == "https" && serverUri.host != null &&
                    topicPattern.matches(topic) && key.size == 32,
            ) { "código incompleto" }
            return Pairing(server, topic, key)
        }
    }
}

data class Window(
    val label: String,
    val group: String?,
    val kind: String,
    val usedPercent: Double,
    val resetsAt: Instant?,
)

data class Provider(
    val id: String,
    val stale: Boolean,
    val errorCode: String?,
    val windows: List<Window>,
    val collectedAt: Instant? = null,
)

data class Snapshot(val generatedAt: Instant, val providers: List<Provider>)

/** Lança se a chave não confere ou a mensagem foi alterada. */
fun decodeMessage(message: String, key: ByteArray): Snapshot {
    val bytes = Base64.getUrlDecoder().decode(message)
    require(bytes.size > 28) { "mensagem curta" }
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, bytes, 0, 12))
    val zipped = cipher.doFinal(bytes, 12, bytes.size - 12)
    val json = GZIPInputStream(zipped.inputStream()).use { it.readBytes().decodeToString() }
    return parseSnapshot(JSONObject(json))
}

private fun parseSnapshot(json: JSONObject): Snapshot {
    if (json.optInt("v") != PROTOCOL_VERSION) throw UnsupportedVersionException()
    val providers = json.getJSONArray("providers")
    return Snapshot(
        generatedAt = Instant.parse(json.getString("at")),
        providers = List(providers.length()) { i ->
            val provider = providers.getJSONObject(i)
            val windows = provider.getJSONArray("w")
            Provider(
                id = provider.getString("p"),
                stale = provider.optBoolean("s"),
                errorCode = provider.textOrNull("e"),
                windows = List(windows.length()) { j ->
                    val window = windows.getJSONObject(j)
                    Window(
                        label = window.getString("l"),
                        group = window.textOrNull("g"),
                        kind = window.optString("k"),
                        usedPercent = window.getDouble("u").coerceIn(0.0, 100.0),
                        resetsAt = window.textOrNull("r")?.let(Instant::parse),
                    )
                },
                collectedAt = provider.textOrNull("at")?.let(Instant::parse),
            )
        },
    )
}

private fun JSONObject.textOrNull(name: String) = if (isNull(name)) null else getString(name)
