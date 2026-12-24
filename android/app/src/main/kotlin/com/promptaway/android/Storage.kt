package com.promptaway.android

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

data class Pairing(val host: String, val port: Int, val token: String)

/** A prompt waits here until the Mac confirms it. Its id stops a retry from running twice. */
data class Unsent(val id: String, val session: String?, val folder: String?, val text: String, val failed: String? = null, val picks: Picks? = null)

class Storage(context: Context) {
    private val prefs = context.getSharedPreferences("promptaway", Context.MODE_PRIVATE)

    var pairing: Pairing?
        get() {
            val host = prefs.getString("host", null) ?: return null
            val token = prefs.getString("token", null)?.let(::decrypt) ?: return null
            return Pairing(host, prefs.getInt("port", 4587), token)
        }
        set(value) = prefs.edit().apply {
            if (value == null) clear() else putString("host", value.host).putInt("port", value.port).putString("token", encrypt(value.token))
        }.apply()

    var listHidden: Boolean
        get() = prefs.getBoolean("listHidden", false)
        set(value) = prefs.edit().putBoolean("listHidden", value).apply()

    var macSound: Boolean
        get() = prefs.getBoolean("macSound", true)
        set(value) = prefs.edit().putBoolean("macSound", value).apply()

    var askedToNotify: Boolean
        get() = prefs.getBoolean("askedToNotify", false)
        set(value) = prefs.edit().putBoolean("askedToNotify", value).apply()

    /** Sessions the person wants to hear about, each with the last ending they know of, in the Mac's time. */
    var tell: Map<String, Double>
        get() = runCatching { JSONObject(prefs.getString("tell", "{}")!!).run { keys().asSequence().associateWith { getDouble(it) } } }.getOrDefault(emptyMap())
        private set(value) = prefs.edit().putString("tell", JSONObject(value).toString()).apply()

    /** The last hundred are plenty. Conversations come and go. */
    fun tell(session: String, since: Double) { tell = (tell - session + (session to since)).entries.toList().takeLast(100).associate { it.toPair() } }
    fun dontTell(session: String) { tell = tell - session }

    /** Finished, but the recap wasn't looked at yet. */
    var unread: Set<String>
        get() = prefs.getStringSet("unread", null).orEmpty().toSet()
        set(value) = prefs.edit().putStringSet("unread", value).apply()

    var unsent: List<Unsent>
        get() = runCatching {
            val array = JSONArray(prefs.getString("unsent", "[]"))
            List(array.length()) { array.getJSONObject(it) }.map { o ->
                fun text(key: String) = if (o.isNull(key)) null else o.getString(key)
                val picks = o.optJSONObject("picks")?.let { p -> Picks(p.optString("model").ifEmpty { null }, p.optString("effort").ifEmpty { null }, p.optString("mode").ifEmpty { null }) }
                Unsent(o.getString("id"), text("session"), text("folder"), o.getString("text"), text("failed"), picks)
            }
        }.getOrDefault(emptyList())
        set(value) {
            val array = JSONArray(value.map { u ->
                JSONObject().put("id", u.id).put("session", u.session).put("folder", u.folder).put("text", u.text).put("failed", u.failed).apply { u.picks?.let { put("picks", it.json()) } }
            })
            prefs.edit().putString("unsent", array.toString()).apply()
        }

    // The pairing token can run prompts on the Mac, so its key never leaves the phone's secure hardware.
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey("pairing", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder("pairing", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    private fun encrypt(text: String): String = Cipher.getInstance("AES/GCM/NoPadding").run {
        init(Cipher.ENCRYPT_MODE, key())
        Base64.encodeToString(iv + doFinal(text.toByteArray()), Base64.NO_WRAP)
    }

    private fun decrypt(text: String): String? = runCatching {
        val bytes = Base64.decode(text, Base64.NO_WRAP)
        Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
            String(doFinal(bytes, 12, bytes.size - 12))
        }
    }.getOrNull()
}
