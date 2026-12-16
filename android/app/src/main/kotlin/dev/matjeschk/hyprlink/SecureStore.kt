package dev.matjeschk.hyprlink

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Key/value store whose values are AES-256-GCM encrypted with a non-exportable AndroidKeyStore key. */
class SecureStore(private val context: Context) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("key").orEmpty()
        if (key.isEmpty()) return result.error("INVALID", "key required", null)
        when (call.method) {
            "get" -> result.success(get(context, key))
            "set" -> {
                val ok = set(context, key, call.argument<String>("value"))
                if (ok) result.success(null) else result.error("KEYSTORE", "Failed to store encrypted value", null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL = "dev.matjeschk.hyprlink/store"
        private const val PREFS_NAME = "hyprlink_secure"
        private const val ALIAS = "hyprlink_store_key"
        private const val VERSION_AAD_PREFIX = "v2:"
        private val lock = Any()

        fun get(context: Context, key: String): String? = synchronized(lock) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val stored = prefs.getString(key, null) ?: return null
            return try {
                if (stored.startsWith(VERSION_AAD_PREFIX)) {
                    decrypt(stored.removePrefix(VERSION_AAD_PREFIX), aad = key)
                } else {
                    // Seamless one-time upgrade from legacy un-bound ciphertext to AAD-bound v2
                    val plain = decrypt(stored, aad = null)
                    runCatching { prefs.edit().putString(key, encrypt(plain, aad = key)).apply() }
                    plain
                }
            } catch (_: AEADBadTagException) {
                prefs.edit().remove(key).apply()
                null
            } catch (_: IllegalArgumentException) {
                prefs.edit().remove(key).apply()
                null
            } catch (_: IndexOutOfBoundsException) {
                prefs.edit().remove(key).apply()
                null
            } catch (_: Exception) {
                // Transient Keystore/provider errors must never wipe stored credentials
                null
            }
        }

        fun set(context: Context, key: String, value: String?): Boolean = synchronized(lock) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (value == null) {
                prefs.edit().remove(key).commit()
            } else {
                try {
                    prefs.edit().putString(key, encrypt(value, aad = key)).commit()
                } catch (_: Exception) {
                    // Keep prior stored value intact on transient Keystore failures, but report failure to caller
                    false
                }
            }
        }

        private fun secretKey(): SecretKey {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
                init(
                    KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256)
                        .build(),
                )
                generateKey()
            }
        }

        private fun encrypt(plain: String, aad: String): String {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.ENCRYPT_MODE, secretKey())
                updateAAD(aad.toByteArray(Charsets.UTF_8))
            }
            val ct = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
            return VERSION_AAD_PREFIX +
                Base64.encodeToString(cipher.iv, Base64.NO_WRAP) +
                ":" +
                Base64.encodeToString(ct, Base64.NO_WRAP)
        }

        private fun decrypt(stored: String, aad: String?): String {
            val parts = stored.split(":", limit = 2)
            if (parts.size != 2) throw IllegalArgumentException("Malformed ciphertext")
            val (iv, ct) = parts
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)))
                if (aad != null) updateAAD(aad.toByteArray(Charsets.UTF_8))
            }
            return String(cipher.doFinal(Base64.decode(ct, Base64.NO_WRAP)), Charsets.UTF_8)
        }
    }
}
