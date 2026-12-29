package com.techbysh.cliply.vault

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import java.io.File

/**
 * Copies secrets and later removes them, but only if the clipboard still holds Cliply's own copy.
 *
 * Each copy carries a random tag. The tag says nothing about the content and is all that is kept.
 * Android lets an app look at the clipboard only while it is in front (always before Android 10),
 * so a copy that expires while Cliply is away is checked when the person comes back. Checking and
 * clearing are two calls: a copy made by another app exactly between them can't be ruled out.
 */
class VaultClipboard(context: Context, private val onChange: () -> Unit) {
    private class Copy(val tag: String, val total: Long, val expires: Long)

    private val clipboard = context.getSystemService(ClipboardManager::class.java)
    private val note = File(context.noBackupFilesDir, "vault-clip")
    private val handler = Handler(Looper.getMainLooper())
    private val listener = ClipboardManager.OnPrimaryClipChangedListener { check() }
    private val expire = Runnable { check() }
    private var copy: Copy? = null

    init {
        // Only present if Cliply was closed while a copy was waiting to be cleared.
        if (note.exists()) {
            val tag = runCatching { note.readText() }.getOrNull()
            // The tag has outlived the process that knew the time, so it has expired.
            if (tag.isNullOrEmpty()) note.delete() else follow(Copy(tag, 0, 0))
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
            runCatching { note.writeText(tag) } // Without it, only a restart of Cliply is missed.
            follow(Copy(tag, total, SystemClock.elapsedRealtime() + total))
        }
        onChange()
    }

    /** Milliseconds left and in total, or null if there is nothing to clear. */
    fun state(): Pair<Long, Long>? = copy?.let { (it.expires - SystemClock.elapsedRealtime()).coerceAtLeast(0) to it.total }

    /**
     * Returns false if the clipboard no longer holds the copy, in which case it is left alone. Null
     * if Android doesn't let Cliply look right now; the timer goes on.
     */
    fun clearNow(): Boolean? {
        val tag = copy?.tag ?: return false
        val ours = tagOf(describe() ?: return null) == tag
        if (ours) clear()
        forget()
        onChange()
        return ours
    }

    fun onFocusChanged(hasFocus: Boolean) {
        // Android updates its own idea of the app in front slightly later.
        if (hasFocus && copy != null) {
            check()
            handler.postDelayed(expire, 400)
        }
    }

    private fun follow(next: Copy) {
        copy = next
        clipboard.addPrimaryClipChangedListener(listener)
        handler.postDelayed(expire, (next.expires - SystemClock.elapsedRealtime()).coerceAtLeast(0))
    }

    private fun check() {
        val held = copy ?: return
        val description = describe() ?: return // Not visible to us now; looked at again on return.
        val left = held.expires - SystemClock.elapsedRealtime()
        if (tagOf(description) == held.tag) {
            if (left > 0) {
                handler.removeCallbacks(expire)
                handler.postDelayed(expire, left)
                return
            }
            clear()
        }
        forget() // Cleared, or replaced by something that isn't ours to touch.
        onChange()
    }

    private fun clear() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            clipboard.clearPrimaryClip()
        } else {
            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
        }
    }

    private fun forget() {
        clipboard.removePrimaryClipChangedListener(listener)
        handler.removeCallbacks(expire)
        if (copy != null) note.delete()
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

        fun tagOf(description: ClipDescription): String? =
            runCatching { description.extras?.getString(TAG) }.getOrNull()
    }
}
