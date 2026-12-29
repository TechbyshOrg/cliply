package com.techbysh.cliply.vault

import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec

/**
 * An AES key that lives in the phone's secure hardware and works once for each successful strong
 * biometric check. The vault never trusts a "yes" from the prompt: without the check, the
 * hardware refuses to decrypt. Android 9 and later.
 */
class VaultBiometrics(private val activity: Activity) {
    enum class Failure { CANCELLED, USE_PASSWORD, LOCKED_OUT, INVALIDATED, UNAVAILABLE }

    private var running: CancellationSignal? = null
    val isPrompting get() = running != null

    /** "fingerprint", "face" or "biometrics", for wording. Null if this phone can't be used. */
    fun kind(): String? {
        if (!isReady()) return null
        val packages = activity.packageManager
        val finger = packages.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        val other = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            (packages.hasSystemFeature(PackageManager.FEATURE_FACE) || packages.hasSystemFeature(PackageManager.FEATURE_IRIS))
        return if (finger && !other) "fingerprint" else "biometrics"
    }

    /** True if a strong biometric is enrolled. Whether the key is in hardware is checked when it is made. */
    @Suppress("DEPRECATION")
    private fun isReady(): Boolean = try {
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
                activity.getSystemService(BiometricManager::class.java)
                    ?.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
            Build.VERSION.SDK_INT == Build.VERSION_CODES.Q ->
                activity.getSystemService(BiometricManager::class.java)?.canAuthenticate() == BiometricManager.BIOMETRIC_SUCCESS
            Build.VERSION.SDK_INT == Build.VERSION_CODES.P ->
                activity.getSystemService(android.hardware.fingerprint.FingerprintManager::class.java)
                    ?.run { isHardwareDetected && hasEnrolledFingerprints() } == true
            else -> false
        }
    } catch (_: RuntimeException) {
        false
    }

    /** Makes a new key and returns a cipher waiting for the biometric check, or null if unsupported. */
    fun newKey(): Cipher? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !isReady()) return null
        deleteKey()
        try {
            val key = generate()
            if (!isProtectedByHardware(key)) {
                deleteKey()
                return null
            }
            return cipher().apply { init(Cipher.ENCRYPT_MODE, key) }
        } catch (_: GeneralSecurityException) {
            deleteKey()
        } catch (_: RuntimeException) {
            deleteKey() // Keystore reports some hardware faults this way.
        }
        return null
    }

    private fun generate(): SecretKey {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)
        ) {
            try {
                return generate(strongBox = true)
            } catch (_: StrongBoxUnavailableException) {
                // Optional hardware; the phone's normal secure environment is used instead.
            }
        }
        return generate(strongBox = false)
    }

    @SuppressLint("NewApi", "WrongConstant")
    private fun generate(strongBox: Boolean): SecretKey {
        val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        } // Before Android 11, a check for every use by a strong biometric is the default.
        if (strongBox) spec.setIsStrongBoxBacked(true)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).run {
            init(spec.build())
            generateKey()
        }
    }

    private fun isProtectedByHardware(key: SecretKey): Boolean {
        val info = SecretKeyFactory.getInstance(key.algorithm, PROVIDER)
            .getKeySpec(key, KeyInfo::class.java) as KeyInfo
        if (!info.isUserAuthenticationRequired || !info.isUserAuthenticationRequirementEnforcedBySecureHardware) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return info.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
        }
        @Suppress("DEPRECATION")
        return info.isInsideSecureHardware
    }

    /**
     * Returns a cipher waiting for the biometric check. Null means that Android cancelled the key,
     * because biometrics or the screen lock changed. Other faults are reported, not acted on.
     */
    fun existingKey(nonce: ByteArray): Cipher? = try {
        val key = keyStore().getKey(ALIAS, null) as SecretKey?
        key?.let { cipher().apply { init(Cipher.DECRYPT_MODE, it, GCMParameterSpec(128, nonce)) } }
    } catch (_: KeyPermanentlyInvalidatedException) {
        null
    } catch (_: UnrecoverableKeyException) {
        null
    } catch (_: Exception) {
        fail(VaultError.BIOMETRICS)
    }

    fun deleteKey() {
        try {
            keyStore().deleteEntry(ALIAS)
        } catch (_: Exception) {
            // Without its wrapped copy of the vault key, a leftover key opens nothing.
        }
    }

    private fun keyStore() = KeyStore.getInstance(PROVIDER).apply { load(null) }
    private fun cipher() = Cipher.getInstance("AES/GCM/NoPadding")

    /** Shows Android's own prompt. Exactly one of the callbacks runs, on the main thread. */
    fun prompt(title: String, cancel: String, cipher: Cipher, onSuccess: (Cipher) -> Unit, onFailure: (Failure) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || running != null) return onFailure(Failure.UNAVAILABLE)
        val signal = CancellationSignal()
        running = signal
        var done = false
        fun finish(action: () -> Unit) {
            if (done) return
            done = true
            if (running === signal) running = null
            action()
        }
        val prompt = BiometricPrompt.Builder(activity)
            .setTitle(title)
            .setNegativeButton(cancel, activity.mainExecutor) { _, _ -> finish { onFailure(Failure.USE_PASSWORD) } }
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                }
            }
            .build()
        try {
            prompt.authenticate(
                BiometricPrompt.CryptoObject(cipher), signal, activity.mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = finish {
                        val released = result.cryptoObject?.cipher
                        if (released == null) onFailure(Failure.UNAVAILABLE) else onSuccess(released)
                    }

                    override fun onAuthenticationError(code: Int, message: CharSequence?) = finish {
                        onFailure(
                            when (code) {
                                BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT,
                                BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT -> Failure.LOCKED_OUT
                                BiometricPrompt.BIOMETRIC_ERROR_CANCELED,
                                BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
                                BiometricPrompt.BIOMETRIC_ERROR_TIMEOUT -> Failure.CANCELLED
                                else -> Failure.UNAVAILABLE
                            }
                        )
                    }
                },
            )
        } catch (_: RuntimeException) {
            finish { onFailure(Failure.UNAVAILABLE) }
        }
    }

    fun cancel() {
        running?.cancel()
        running = null
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "cliply_vault_biometric"
    }
}
