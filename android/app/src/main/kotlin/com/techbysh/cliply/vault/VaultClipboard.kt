package com.techbysh.cliply.vault

import android.app.AppOpsManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import java.io.File

/** What is remembered about a copy, also after Cliply was closed. Says nothing about its content. */
class ClipNote(
    val tag: String,
    val total: Long,
    /** In time since the phone started, so that changing the clock has no effect. */
    val expires: Long,
    val boot: Long,
    /** Android let Cliply see this copy, so finding nothing later means that it is gone. */
    val seen: Boolean,
) {
    fun encode() = listOf(tag, total, expires, boot, if (seen) 1 else 0).joinToString(" ")

    companion object {
        /** A copy whose time can't be known, such as one from before a restart, has expired. */
        fun decode(text: String, now: Long, boot: Long): ClipNote? {
            val parts = text.trim().split(" ")
            val tag = parts[0].ifEmpty { return null }
            val (total, expires, madeIn) = List(3) { parts.getOrNull(it + 1)?.toLongOrNull() ?: 0 }
            val known = madeIn == boot && total > 0 && expires - now <= total
            return ClipNote(tag, total, if (known) expires else now, boot, parts.getOrNull(4) == "1")
        }
    }
}

/**
 * Copies secrets and later removes them, but only if the clipboard still holds Cliply's own copy.
 *
 * Each copy carries a random tag. The tag, and when the copy expires, are all that is kept.
 * Android lets an app look at the clipboard only while it is in front (always before Android 10),
 * so a copy that expires while Cliply is away is checked when the person comes back. Checking and
 * clearing are two calls: a copy made by another app exactly between them can't be ruled out.
 */
class VaultClipboard(
    private val context: Context,
    /** When Cliply's window came to the front, or null if it isn't there. */
    private val focusedSince: () -> Long?,
    private val onChange: () -> Unit,
) {
    /** What became of the copy. After the last two it is still followed. */
    enum class Outcome { CLEARED, REPLACED, UNKNOWN, FAILED }

    private enum class Holds { OURS, OTHER, UNKNOWN }

    private val clipboard = context.getSystemService(ClipboardManager::class.java)
    private val file = File(context.noBackupFilesDir, "vault-clip")
    private val boot = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, 0).toLong()
    private val handler = Handler(Looper.getMainLooper())
    private val listener = ClipboardManager.OnPrimaryClipChangedListener { check() }
    private val expire = Runnable { check() }
    private var copy: ClipNote? = null

    init {
        // Only present if Cliply was closed while a copy was waiting to be cleared.
        if (file.exists()) {
            val note = runCatching { ClipNote.decode(file.readText(), SystemClock.elapsedRealtime(), boot) }.getOrNull()
            if (note == null) file.delete() else follow(note)
        }
    }

    /** Throws if Android refuses the text, for example because it is too long. */
    fun copy(text: ByteArray, clearSeconds: Int) {
        val tag = VaultCrypto.toHex(VaultCrypto.random(16))
        val clip = ClipData.newPlainText("", String(text, Charsets.UTF_8))
        clip.description.extras = PersistableBundle().apply {
            putBoolean(SENSITIVE, true)
            putString(TAG, tag)
        }
        clipboard.setPrimaryClip(clip)
        forget() // Only now: if Android refused, an earlier copy still has to be cleared.
        if (clearSeconds > 0) {
            val total = clearSeconds * 1000L
            val seen = describe()?.let(::tagOf) == tag
            val note = ClipNote(tag, total, SystemClock.elapsedRealtime() + total, boot, seen)
            runCatching { file.writeText(note.encode()) } // Without it, only a restart of Cliply is missed.
            follow(note)
        }
        onChange()
    }

    /** Milliseconds left and in total, or null if there is nothing to clear. */
    fun state(): Pair<Long, Long>? = copy?.let { (it.expires - SystemClock.elapsedRealtime()).coerceAtLeast(0) to it.total }

    /** Anything that isn't Cliply's own copy is left alone. */
    fun clearNow(): Outcome {
        val held = copy ?: return Outcome.REPLACED
        val outcome = when (holds(held)) {
            Holds.UNKNOWN -> return Outcome.UNKNOWN
            Holds.OTHER -> Outcome.REPLACED
            Holds.OURS -> if (clear(held)) Outcome.CLEARED else return Outcome.FAILED
        }
        forget()
        onChange()
        return outcome
    }

    fun onFocusChanged(hasFocus: Boolean) {
        // Android updates its own idea of the app in front slightly later.
        if (hasFocus && copy != null) {
            check()
            handler.postDelayed(expire, SETTLED_MS)
        }
    }

    private fun follow(next: ClipNote) {
        copy = next
        clipboard.addPrimaryClipChangedListener(listener)
        checkIn(next.expires - SystemClock.elapsedRealtime())
    }

    private fun checkIn(delay: Long) {
        handler.removeCallbacks(expire)
        handler.postDelayed(expire, delay.coerceAtLeast(0))
    }

    private fun check() {
        val held = copy ?: return
        val left = held.expires - SystemClock.elapsedRealtime()
        when (holds(held)) {
            Holds.UNKNOWN -> return // Looked at again on return.
            Holds.OTHER -> Unit
            Holds.OURS -> if (left > 0) return checkIn(left) else if (!clear(held)) return checkIn(RETRY_MS)
        }
        forget() // Cleared, or replaced by something that isn't ours to touch.
        onChange()
    }

    private fun holds(held: ClipNote): Holds {
        val description = describe()
        return when {
            description != null -> if (tagOf(description) == held.tag) Holds.OURS else Holds.OTHER
            // Android answers the same for an empty clipboard as for one it won't show.
            canLook(held) -> Holds.OTHER
            else -> Holds.UNKNOWN
        }
    }

    private fun canLook(held: ClipNote): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        val since = focusedSince() ?: return false
        return held.seen && SystemClock.elapsedRealtime() - since >= SETTLED_MS && isAllowed()
    }

    /** Some systems let people take clipboard access away from an app. */
    private fun isAllowed(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && runCatching {
        context.getSystemService(AppOpsManager::class.java)
            .unsafeCheckOpNoThrow("android:read_clipboard", Process.myUid(), context.packageName) == AppOpsManager.MODE_ALLOWED
    }.getOrDefault(false)

    /** Asks Android to clear, then looks whether it did. */
    private fun clear(held: ClipNote): Boolean {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                clipboard.clearPrimaryClip()
            } else {
                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
            }
        }.onFailure { return false }
        return holds(held) != Holds.OURS
    }

    private fun forget() {
        clipboard.removePrimaryClipChangedListener(listener)
        handler.removeCallbacks(expire)
        if (copy != null) file.delete()
        copy = null
    }

    private fun describe(): ClipDescription? = runCatching { clipboard.primaryClipDescription }.getOrNull()

    /** For the normal Paste button: whether the clipboard is marked as a secret, by any app. */
    fun holdsSecret(): Boolean {
        val extras = describe()?.extras ?: return false
        return runCatching { extras.getBoolean(SENSITIVE) || extras.containsKey(TAG) }.getOrDefault(false)
    }

    fun dispose() {
        clipboard.removePrimaryClipChangedListener(listener)
        handler.removeCallbacks(expire)
    }

    private companion object {
        /** `ClipDescription.EXTRA_IS_SENSITIVE`, which password apps also set before Android 13. */
        const val SENSITIVE = "android.content.extra.IS_SENSITIVE"
        const val TAG = "com.techbysh.cliply.copy"
        const val SETTLED_MS = 400L
        const val RETRY_MS = 5_000L

        fun tagOf(description: ClipDescription): String? =
            runCatching { description.extras?.getString(TAG) }.getOrNull()
    }
}
