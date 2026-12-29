package com.techbysh.cliply.vault

import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.Normalizer
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.bouncycastle.crypto.generators.Argon2BytesGenerator
import org.bouncycastle.crypto.params.Argon2Parameters

/** Why a vault operation did not happen. Carries no content, so it is safe to report. */
enum class VaultError {
    /** No unlocked session, or the session this call belonged to has ended. */
    LOCKED,

    /** The password did not open the vault. */
    AUTH,

    /** Too many attempts; see [VaultException.waitMs]. */
    WAIT,

    /** Stored bytes are missing or altered. Never used for a wrong password. */
    DAMAGED,

    /** Written by a later version of the app. */
    NEWER,
    STORAGE,
    MEMORY,
    WEAK_PASSWORD,
    INVALID,
    TOO_LARGE,
    MISSING,

    /** Biometric unlock is off, unavailable, or was cancelled by Android. */
    BIOMETRICS,
    NOT_A_BACKUP,
    BACKUP_DAMAGED,
    BACKUP_NEWER,

    /** Wrong backup password, or a file altered on purpose. The two look the same. */
    BACKUP_AUTH,
}

class VaultException(val error: VaultError, val waitMs: Long = 0) : Exception(error.name)

internal fun fail(error: VaultError): Nothing = throw VaultException(error)

/** Argon2id cost settings. Stored with every vault and backup so that they can be raised later. */
data class KdfParams(val memoryKiB: Int, val iterations: Int, val lanes: Int) {
    companion object {
        val VAULT = KdfParams(memoryKiB = 47_104, iterations = 2, lanes = 1)
        val BACKUP = KdfParams(memoryKiB = 47_104, iterations = 4, lanes = 1)
    }

    /** Refuses settings weaker than OWASP's minimum, or large enough to freeze the app. */
    val isAcceptable: Boolean
        get() = memoryKiB in 19_456..131_072 && iterations in 2..12 && lanes in 1..4
}

/**
 * Standard parts only: AES-256-GCM from Android's own provider and Argon2id from Bouncy Castle.
 */
internal object VaultCrypto {
    const val KEY_BYTES = 32
    const val SALT_BYTES = 16
    const val ID_BYTES = 16
    private const val NONCE_BYTES = 12
    private const val TAG_BITS = 128
    private const val PAD = 256
    private const val SEAL_VERSION: Byte = 1

    private val random = SecureRandom()

    fun random(size: Int) = ByteArray(size).also(random::nextBytes)

    fun nextInt(bound: Int) = random.nextInt(bound)

    /**
     * Unicode NFC, then UTF-8, so that an accent typed as one character or as two gives the
     * same key. Spaces and case are kept exactly. The caller wipes the result.
     */
    fun normalise(password: ByteArray): ByteArray {
        if (password.all { it >= 0 }) return password.copyOf()
        val text = String(password, Charsets.UTF_8)
        return Normalizer.normalize(text, Normalizer.Form.NFC).toByteArray(Charsets.UTF_8)
    }

    fun deriveKey(password: ByteArray, salt: ByteArray, params: KdfParams): ByteArray {
        val secret = normalise(password)
        try {
            val generator = Argon2BytesGenerator()
            generator.init(
                Argon2Parameters.Builder(Argon2Parameters.ARGON2_id)
                    .withVersion(Argon2Parameters.ARGON2_VERSION_13)
                    .withMemoryAsKB(params.memoryKiB)
                    .withIterations(params.iterations)
                    .withParallelism(params.lanes)
                    .withSalt(salt)
                    .build()
            )
            return ByteArray(KEY_BYTES).also { generator.generateBytes(secret, it) }
        } catch (_: OutOfMemoryError) {
            // Reported, never answered with cheaper settings.
            fail(VaultError.MEMORY)
        } finally {
            secret.fill(0)
        }
    }

    /**
     * Encrypts [plain] under a fresh random nonce, padded so that its exact length does not show.
     * Layout: version, nonce, ciphertext with tag.
     */
    fun seal(key: ByteArray, plain: ByteArray, aad: ByteArray): ByteArray {
        val padded = ByteArray((plain.size + 4 + PAD - 1) / PAD * PAD)
        try {
            putInt(padded, 0, plain.size)
            plain.copyInto(padded, 4)
            val nonce = random(NONCE_BYTES)
            val cipher = cipher(Cipher.ENCRYPT_MODE, key, nonce)
            cipher.updateAAD(aad)
            return byteArrayOf(SEAL_VERSION) + nonce + cipher.doFinal(padded)
        } finally {
            padded.fill(0)
        }
    }

    /** Returns null if [sealed] was altered, or if the key or [aad] is not the one used to seal. */
    fun open(key: ByteArray, sealed: ByteArray, aad: ByteArray): ByteArray? {
        if (sealed.size < 1 + NONCE_BYTES + TAG_BITS / 8 || sealed[0] != SEAL_VERSION) return null
        val padded = try {
            val cipher = cipher(Cipher.DECRYPT_MODE, key, sealed.copyOfRange(1, 1 + NONCE_BYTES))
            cipher.updateAAD(aad)
            cipher.doFinal(sealed, 1 + NONCE_BYTES, sealed.size - 1 - NONCE_BYTES)
        } catch (_: GeneralSecurityException) {
            return null
        }
        try {
            if (padded.size < 4) return null
            val size = getInt(padded, 0)
            if (size < 0 || size > padded.size - 4) return null
            return padded.copyOfRange(4, 4 + size)
        } finally {
            padded.fill(0)
        }
    }

    private fun cipher(mode: Int, key: ByteArray, nonce: ByteArray): Cipher =
        Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BITS, nonce))
        }

    fun sha256(vararg parts: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").run {
            parts.forEach(::update)
            digest()
        }

    fun toHex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    fun fromHex(hex: String): ByteArray {
        if (hex.length != ID_BYTES * 2 || hex.any { it !in '0'..'9' && it !in 'a'..'f' }) {
            fail(VaultError.INVALID)
        }
        return ByteArray(ID_BYTES) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    }

    private fun putInt(target: ByteArray, at: Int, value: Int) {
        for (i in 0..3) target[at + i] = (value ushr (24 - 8 * i)).toByte()
    }

    private fun getInt(source: ByteArray, at: Int): Int =
        (0..3).fold(0) { value, i -> (value shl 8) or (source[at + i].toInt() and 0xff) }
}
