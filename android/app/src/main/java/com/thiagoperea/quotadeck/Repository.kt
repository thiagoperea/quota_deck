package com.thiagoperea.quotadeck

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Guarda o pareamento (cifrado pelo Keystore) e a última mensagem recebida. */
class Repository(context: Context) {
    private val prefs = context.getSharedPreferences("remote", Context.MODE_PRIVATE)

    fun pairing(): Pairing? = runCatching {
        Pairing.parse(open(prefs.getString("pairing", null)!!))
    }.getOrNull()

    fun pair(uri: String) {
        Pairing.parse(uri)
        prefs.edit().putString("pairing", seal(uri)).remove("message").apply()
    }

    fun unpair() = prefs.edit().clear().apply()

    fun cached(pairing: Pairing): Snapshot? = runCatching {
        decodeMessage(prefs.getString("message", null)!!, pairing.key)
    }.getOrNull()

    /**
     * Busca a última mensagem do relay. Devolve a leitura mais nova conhecida;
     * mensagem que não decifra ou mais antiga que a guardada é ignorada.
     * Bloqueante: chamar fora da thread principal.
     */
    fun refresh(pairing: Pairing): Snapshot? {
        val connection = URL(pairing.latestUrl).openConnection() as HttpURLConnection
        connection.connectTimeout = 10_000
        connection.readTimeout = 10_000
        val body = try {
            check(connection.responseCode == 200) { "servidor respondeu ${connection.responseCode}" }
            connection.inputStream.use { it.readBytes().decodeToString() }
        } finally {
            connection.disconnect()
        }
        val message = body.lineSequence()
            .filter { it.isNotBlank() }
            .map(::JSONObject)
            .lastOrNull { it.optString("event") == "message" }
            ?.getString("message")
        val previous = cached(pairing)
        if (message == null) return previous
        val fresh = try {
            decodeMessage(message, pairing.key)
        } catch (error: UnsupportedVersionException) {
            throw error
        } catch (_: Exception) {
            return previous
        }
        if (previous != null && fresh.generatedAt < previous.generatedAt) return previous
        prefs.edit().putString("message", message).apply()
        return fresh
    }

    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as SecretKey?)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }

    private fun seal(text: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        return Base64.encodeToString(cipher.iv + cipher.doFinal(text.toByteArray()), Base64.NO_WRAP)
    }

    private fun open(sealed: String): String {
        val bytes = Base64.decode(sealed, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, bytes, 0, 12))
        return cipher.doFinal(bytes, 12, bytes.size - 12).decodeToString()
    }

    private companion object {
        const val ALIAS = "quotadeck-pairing"
    }
}
