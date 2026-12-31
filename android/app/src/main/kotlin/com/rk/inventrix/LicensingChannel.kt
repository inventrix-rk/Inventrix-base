package com.rk.inventrix

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Device identity (non-exportable ECDSA P-256 key) and protection of the local
 * licence state (AES-GCM key), both in the Android Keystore.
 */
class LicensingChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.rk.inventrix/licensing").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "identity" -> result.success(identity())
                "sign" -> result.success(sign(call.arguments as ByteArray))
                "protect" -> result.success(protect(call.arguments as ByteArray))
                "unprotect" -> result.success(unprotect(call.arguments as ByteArray))
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            // The class name only: messages can contain key details.
            result.error("licensing", error.javaClass.simpleName, null)
        }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(PROVIDER).apply { load(null) }

    private fun identity(): Map<String, Any> {
        if (!keyStore().containsAlias(DEVICE_KEY)) generateDeviceKey()
        val store = keyStore()
        val privateKey = store.getKey(DEVICE_KEY, null) as PrivateKey
        return mapOf(
            "publicKey" to store.getCertificate(DEVICE_KEY).publicKey.encoded,
            "hardwareBacked" to isHardwareBacked(privateKey),
            "hardwareHint" to hardwareHint(),
        )
    }

    private fun generateDeviceKey() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                generate(strongBox = true)
                return
            } catch (ignored: Exception) {
                // No StrongBox: use the normal (usually TEE-backed) Keystore.
            }
        }
        generate(strongBox = false)
    }

    private fun generate(strongBox: Boolean) {
        val spec = KeyGenParameterSpec.Builder(DEVICE_KEY, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            spec.setIsStrongBoxBacked(true)
        }
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER).apply {
            initialize(spec.build())
            generateKeyPair()
        }
    }

    @Suppress("DEPRECATION")
    private fun isHardwareBacked(key: PrivateKey): Boolean = try {
        KeyFactory.getInstance(key.algorithm, PROVIDER)
            .getKeySpec(key, KeyInfo::class.java)
            .isInsideSecureHardware
    } catch (ignored: Exception) {
        false
    }

    /** Survives reinstall (same signing key). A hint for the administrator only. */
    private fun hardwareHint(): String {
        val id = Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)
            ?: return ""
        return MessageDigest.getInstance("SHA-256")
            .digest("inventrix-hint:$id".toByteArray())
            .joinToString("") { "%02x".format(it) }
    }

    private fun sign(data: ByteArray): ByteArray {
        val key = keyStore().getKey(DEVICE_KEY, null) as PrivateKey
        val der = Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(data)
            sign()
        }
        return derToRaw(der)
    }

    /** DER SEQUENCE { INTEGER r, INTEGER s } to 64 bytes r||s. */
    private fun derToRaw(der: ByteArray): ByteArray {
        val raw = ByteArray(64)
        var at = if (der[1].toInt() and 0x80 != 0) 2 + (der[1].toInt() and 0x7f) else 2
        for (part in 0..1) {
            val length = der[at + 1].toInt()
            var from = at + 2
            val end = from + length
            while (end - from > 32) from++
            System.arraycopy(der, from, raw, part * 32 + 32 - (end - from), end - from)
            at = end
        }
        return raw
    }

    private fun stateKey(): SecretKey {
        (keyStore().getKey(STATE_KEY, null) as SecretKey?)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).run {
            init(
                KeyGenParameterSpec.Builder(
                    STATE_KEY,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }
    }

    private fun protect(data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(AES)
        cipher.init(Cipher.ENCRYPT_MODE, stateKey())
        return cipher.iv + cipher.doFinal(data)
    }

    private fun unprotect(data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(AES)
        cipher.init(Cipher.DECRYPT_MODE, stateKey(), GCMParameterSpec(128, data, 0, 12))
        return cipher.doFinal(data, 12, data.size - 12)
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val DEVICE_KEY = "inventrix.licensing.device.v1"
        const val STATE_KEY = "inventrix.licensing.state.v1"
        const val AES = "AES/GCM/NoPadding"
    }
}
