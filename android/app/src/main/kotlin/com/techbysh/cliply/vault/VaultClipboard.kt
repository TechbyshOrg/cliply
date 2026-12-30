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
) : ClipTracker.Board {
    private val clipboard = context.getSystemService(ClipboardManager::class.java)
    private val file = File(context.noBackupFilesDir, "vault-clip")
    private val boot = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, 0).toLong()
    private val handler = Handler(Looper.getMainLooper())
    private val listener = ClipboardManager.OnPrimaryClipChangedListener { check() }
    private val expire = Runnable { check() }
    private var copy: ClipTracker? = null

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
    fun state(): Pair<Long, Long>? =
        copy?.note?.let { (it.expires - SystemClock.elapsedRealtime()).coerceAtLeast(0) to it.total }

    /** Anything that isn't Cliply's own copy is left alone. */
    fun clearNow(): ClipTracker.Outcome {
        val held = copy ?: return ClipTracker.Outcome.NONE
        return held.clearNow().also { if (it.isFinal) finish() else checkIn(ClipTracker.RETRY_MS) }
    }

    fun onFocusChanged(hasFocus: Boolean) {
        val held = copy
        if (!hasFocus || held == null) return
        held.returned()
        check()
        // Android updates its own idea of the app in front slightly later.
        if (copy != null) handler.postDelayed(expire, SETTLED_MS)
    }

    private fun follow(next: ClipNote) {
        copy = ClipTracker(next, this)
        clipboard.addPrimaryClipChangedListener(listener)
        checkIn(next.expires - SystemClock.elapsedRealtime())
    }

    private fun checkIn(delay: Long) {
        handler.removeCallbacks(expire)
        handler.postDelayed(expire, delay.coerceAtLeast(0))
    }

    private fun check() {
        val held = copy ?: return
        val before = held.note
        val step = held.check(SystemClock.elapsedRealtime())
        if (step.outcome?.isFinal == true) return finish()
        step.again?.let(::checkIn)
        if (held.note != before) runCatching { file.writeText(held.note.encode()) }
    }

    private fun finish() {
        forget()
        onChange()
    }

    override fun look(note: ClipNote): ClipTracker.Holds {
        val description = describe()
        return when {
            description != null -> when (tagOf(description)) {
                note.tag -> ClipTracker.Holds.OURS
                CLEARED -> ClipTracker.Holds.EMPTY
                else -> ClipTracker.Holds.OTHER
            }
            // Android answers the same for an empty clipboard as for one it won't show.
            canLook(note) -> ClipTracker.Holds.EMPTY
            else -> ClipTracker.Holds.UNKNOWN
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

    override fun clear() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            clipboard.clearPrimaryClip()
        } else {
            // Older versions can only replace it, with an empty text that says where it came from.
            val empty = ClipData.newPlainText("", "")
            empty.description.extras = PersistableBundle().apply { putString(TAG, CLEARED) }
            clipboard.setPrimaryClip(empty)
        }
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
        return runCatching { extras.getBoolean(SENSITIVE) || extras.getString(TAG, CLEARED) != CLEARED }.getOrDefault(false)
    }

    fun dispose() {
        clipboard.removePrimaryClipChangedListener(listener)
        handler.removeCallbacks(expire)
    }

    private companion object {
        /** `ClipDescription.EXTRA_IS_SENSITIVE`, which password apps also set before Android 13. */
        const val SENSITIVE = "android.content.extra.IS_SENSITIVE"
        const val TAG = "com.techbysh.cliply.copy"
        const val CLEARED = ""
        const val SETTLED_MS = 400L

        fun tagOf(description: ClipDescription): String? =
            runCatching { description.extras?.getString(TAG) }.getOrNull()
    }
}
