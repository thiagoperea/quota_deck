package com.thiagoperea.quotadeck

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.File
import java.net.URLEncoder
import java.util.Base64
import javax.crypto.AEADBadTagException

class ProtocolTest {
    private val vector = JSONObject(File(System.getProperty("remoteVector")!!).readText())
    private val key = Base64.getUrlDecoder().decode(vector.getString("key"))
    private val topic = "qdeck-" + "0f".repeat(16)

    private fun link(server: String = "https://exemplo.test", v: Int = 1) =
        "quotadeck://pair?v=$v&s=${URLEncoder.encode(server, "UTF-8")}" +
            "&t=$topic&k=${vector.getString("key")}"

    @Test
    fun readsTheSharedVector() {
        val snapshot = decodeMessage(vector.getString("message"), key)
        val (antigravity, claude) = snapshot.providers
        assertEquals("antigravity", antigravity.id)
        assertEquals(1.5, antigravity.windows[0].usedPercent, 0.0)
        assertEquals("Gemini Models", antigravity.windows[0].group)
        assertNull(antigravity.windows[1].resetsAt)
        assertNull(antigravity.errorCode)
        assertEquals("RATE_LIMITED", claude.errorCode)
    }

    @Test
    fun rejectsWrongKey() {
        assertThrows(AEADBadTagException::class.java) {
            decodeMessage(vector.getString("message"), ByteArray(32))
        }
    }

    @Test
    fun parsesThePairingLink() {
        val pairing = Pairing.parse(link())
        assertEquals("https://exemplo.test/$topic/json?poll=1&since=latest", pairing.latestUrl)
        assertArrayEquals(key, pairing.key)
    }

    @Test
    fun refusesInsecureServerAndUnknownVersion() {
        assertThrows(IllegalArgumentException::class.java) { Pairing.parse(link("http://exemplo.test")) }
        assertThrows(UnsupportedVersionException::class.java) { Pairing.parse(link(v = 2)) }
    }
}
