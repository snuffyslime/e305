package org.snuffyslime.e305

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.charset.StandardCharsets
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class SecureStorageChannelHandler(
    context: Context,
) : MethodChannel.MethodCallHandler {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "read" -> {
                val key = call.argument<String>("key")
                if (!isValidKey(key)) {
                    result.error("INVALID_ARGS", "Missing or invalid key.", null)
                    return
                }
                runAsync(result) {
                    readSecret(key!!)
                }
            }

            "write" -> {
                val key = call.argument<String>("key")
                val value = call.argument<String>("value")
                if (!isValidKey(key) || value == null) {
                    result.error("INVALID_ARGS", "Missing or invalid key or value.", null)
                    return
                }
                runAsync(result) {
                    writeSecret(key!!, value)
                    null
                }
            }

            "delete" -> {
                val key = call.argument<String>("key")
                if (!isValidKey(key)) {
                    result.error("INVALID_ARGS", "Missing or invalid key.", null)
                    return
                }
                runAsync(result) {
                    deleteSecret(key!!)
                    null
                }
            }

            "deleteAll" -> {
                runAsync(result) {
                    deleteAllSecrets()
                    null
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        try {
            executor.execute {
                try {
                    val value = synchronized(lock) { block() }
                    mainHandler.post { result.success(value) }
                } catch (t: Throwable) {
                    mainHandler.post {
                        result.error(
                            "SECURE_STORAGE_ERROR",
                            t.javaClass.simpleName,
                            null,
                        )
                    }
                }
            }
        } catch (e: RejectedExecutionException) {
            result.error(
                "SECURE_STORAGE_SHUTDOWN",
                "Secure store executor is shut down.",
                null,
            )
        } catch (t: Throwable) {
            result.error(
                "SECURE_STORAGE_ERROR",
                t.javaClass.simpleName,
                null,
            )
        }
    }

    private fun prefs() =
        appContext.getSharedPreferences(SECURE_STORE_PREFS, Context.MODE_PRIVATE)

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE_PROVIDER).apply {
            load(null)
        }
        val existing = keyStore.getEntry(SECURE_STORE_KEY_ALIAS, null)
        if (existing is KeyStore.SecretKeyEntry) {
            return existing.secretKey
        }
        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            ANDROID_KEYSTORE_PROVIDER,
        )
        val spec = KeyGenParameterSpec.Builder(
            SECURE_STORE_KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun resetKeystoreAndPrefs() {
        try {
            val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE_PROVIDER).apply {
                load(null)
            }
            if (keyStore.containsAlias(SECURE_STORE_KEY_ALIAS)) {
                keyStore.deleteEntry(SECURE_STORE_KEY_ALIAS)
            }
        } catch (_: Throwable) {
            // Best-effort cleanup of invalidated alias.
        }
        prefs().edit().clear().commit()
    }

    private fun readSecret(key: String): String? {
        val encoded = prefs().getString(key, null) ?: return null
        val separator = encoded.indexOf(':')
        if (separator <= 0 || separator >= encoded.length - 1) {
            return null
        }
        return try {
            val iv = Base64.decode(encoded.substring(0, separator), Base64.NO_WRAP)
            val ciphertext = Base64.decode(encoded.substring(separator + 1), Base64.NO_WRAP)
            if (!isValidCipherPayload(iv, ciphertext)) {
                return null
            }
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                getOrCreateKey(),
                GCMParameterSpec(GCM_TAG_LENGTH_BITS, iv),
            )
            String(cipher.doFinal(ciphertext), StandardCharsets.UTF_8)
        } catch (_: Throwable) {
            null
        }
    }

    private fun writeSecret(key: String, value: String) {
        try {
            encryptAndStore(key, value)
        } catch (_: KeyPermanentlyInvalidatedException) {
            resetKeystoreAndPrefs()
            encryptAndStore(key, value)
        } catch (_: UnrecoverableKeyException) {
            resetKeystoreAndPrefs()
            encryptAndStore(key, value)
        } catch (_: InvalidKeyException) {
            resetKeystoreAndPrefs()
            encryptAndStore(key, value)
        }
    }

    private fun encryptAndStore(key: String, value: String) {
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(value.toByteArray(StandardCharsets.UTF_8))
        val encoded =
            "${Base64.encodeToString(iv, Base64.NO_WRAP)}:${Base64.encodeToString(ciphertext, Base64.NO_WRAP)}"
        val committed = prefs().edit().putString(key, encoded).commit()
        if (!committed) {
            throw IllegalStateException("Failed to persist encrypted secret.")
        }
    }

    private fun deleteSecret(key: String) {
        val committed = prefs().edit().remove(key).commit()
        if (!committed) {
            throw IllegalStateException("Failed to delete encrypted secret.")
        }
    }

    private fun deleteAllSecrets() {
        val committed = prefs().edit().clear().commit()
        if (!committed) {
            throw IllegalStateException("Failed to clear encrypted secrets.")
        }
    }

    companion object {
        const val CHANNEL_NAME = "org.snuffyslime.e305/secure_storage"
        const val MAX_KEY_LENGTH = 256
        private const val ANDROID_KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val SECURE_STORE_KEY_ALIAS = "e305_secure_store_key"
        private const val SECURE_STORE_PREFS = "e305_secure_secrets"
        private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_LENGTH_BITS = 128
        private const val GCM_IV_LENGTH_BYTES = 12
        private const val GCM_TAG_LENGTH_BYTES = 16

        private val lock = Any()
        private val executor = Executors.newSingleThreadExecutor()

        fun register(context: Context, messenger: BinaryMessenger) {
            MethodChannel(messenger, CHANNEL_NAME)
                .setMethodCallHandler(SecureStorageChannelHandler(context))
        }

        internal fun isValidKey(key: String?): Boolean {
            return !key.isNullOrBlank() && key.length <= MAX_KEY_LENGTH
        }

        internal fun isValidCipherPayload(iv: ByteArray, ciphertext: ByteArray): Boolean {
            return iv.size == GCM_IV_LENGTH_BYTES && ciphertext.size >= GCM_TAG_LENGTH_BYTES
        }
    }
}
