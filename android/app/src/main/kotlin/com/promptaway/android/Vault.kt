package com.promptaway.android

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Keeps the Mac's password on this phone only, encrypted with a key in the phone's secure hardware.
 * The key works only right after a fingerprint, face or the phone's PIN, every single time, and stops working
 * for good if someone adds a new fingerprint. So the password can't be read from a backup, another app,
 * or this app while the phone is in someone else's hands.
 */
class Vault(private val context: Context) {
    private val prefs = context.getSharedPreferences("vault", Context.MODE_PRIVATE)
    private val alias = "mac-password"

    val saved: Boolean get() = prefs.contains("password")

    sealed interface Outcome {
        data class Done(val password: String) : Outcome
        data object Cancelled : Outcome
        data class Failed(val message: String) : Outcome
    }

    /** Asks for the fingerprint, then saves. */
    suspend fun save(activity: Activity, password: String): Outcome {
        forget()
        // The key can only be made when the phone has a screen lock.
        val cipher = try { Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) } }
                     catch (_: Exception) { return Outcome.Failed("Set up a fingerprint or a screen lock on this phone first.") }
        return when (val result = ask(activity, cipher, "Save your Mac’s password", "Only your fingerprint or this phone’s PIN can read it back")) {
            is Outcome.Done -> {
                val sealed = cipher.doFinal(password.toByteArray())
                prefs.edit().putString("password", Base64.encodeToString(cipher.iv + sealed, Base64.NO_WRAP)).apply()
                Outcome.Done("")
            }
            else -> result
        }
    }

    /** Asks for the fingerprint, then gives the password back. */
    suspend fun open(activity: Activity, title: String): Outcome {
        val stored = prefs.getString("password", null)?.let { Base64.decode(it, Base64.NO_WRAP) } ?: return Outcome.Failed("No password is saved.")
        val cipher = try {
            Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, stored, 0, 12)) }
        } catch (_: KeyPermanentlyInvalidatedException) {
            forget()
            return Outcome.Failed("A fingerprint was added or removed on this phone, so the saved password was deleted. Save it again.")
        }
        return when (val result = ask(activity, cipher, title, "Your Mac’s password goes to it through Tailscale")) {
            is Outcome.Done -> runCatching { Outcome.Done(String(cipher.doFinal(stored, 12, stored.size - 12))) }.getOrElse { Outcome.Failed("The password couldn’t be read. Save it again.") }
            else -> result
        }
    }

    fun forget() {
        prefs.edit().remove("password").apply()
        runCatching { KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(alias) }
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setUserAuthenticationRequired(true)
                .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
                .setInvalidatedByBiometricEnrollment(true)
                .build())
            generateKey()
        }
    }

    private suspend fun ask(activity: Activity, cipher: Cipher, title: String, subtitle: String): Outcome = suspendCancellableCoroutine { done ->
        val cancel = CancellationSignal()
        done.invokeOnCancellation { cancel.cancel() }
        val prompt = BiometricPrompt.Builder(activity).setTitle(title).setSubtitle(subtitle)
            .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL).build()
        // Whatever goes wrong here becomes a message, never a closed app.
        try { prompt.authenticate(BiometricPrompt.CryptoObject(cipher), cancel, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) { if (done.isActive) done.resume(Outcome.Done("")) }
                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    if (!done.isActive) return
                    done.resume(if (code == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED || code == BiometricPrompt.BIOMETRIC_ERROR_CANCELED) Outcome.Cancelled
                                else if (code == BiometricPrompt.BIOMETRIC_ERROR_NO_BIOMETRICS || code == BiometricPrompt.BIOMETRIC_ERROR_NO_DEVICE_CREDENTIAL)
                                    Outcome.Failed("Set up a fingerprint or a screen lock on this phone first.")
                                else Outcome.Failed(message.toString()))
                }
            })
        } catch (e: Exception) { if (done.isActive) done.resume(Outcome.Failed("This phone couldn’t ask for your fingerprint.")) }
    }
}
