package com.techbysh.cliply.vault

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import com.techbysh.cliply.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.util.concurrent.Executors
import javax.crypto.Cipher

/**
 * Connects the vault to Flutter over its own channel and to the activity's life. Locking is decided
 * here and in [VaultEngine]; Flutter is told afterwards.
 *
 * Costs nothing until the vault is first opened. Never logs, and reports errors only as codes.
 */
class VaultBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "cliply/vault").apply { setMethodCallHandler(::onCall) }
    private val main = Handler(Looper.getMainLooper())
    private val screen = VaultScreen(activity)
    private val biometrics = VaultBiometrics(activity)
    private val clip = lazy { VaultClipboard(activity.applicationContext, { focusedSince }, ::onClipChanged) }
    private val worker = lazy { Executors.newSingleThreadExecutor() }
    private val storage = lazy { SqliteVaultStorage(activity.applicationContext) }
    private val passwords by lazy {
        VaultPassword(activity.resources.openRawResource(R.raw.common_passwords).use { it.readBytes() })
    }
    private val engine by lazy { VaultEngine(storage.value, AndroidClock(), passwords) }
    private val idle = Runnable { watchIdle() }
    private var documentResult: MethodChannel.Result? = null
    private var backup: ByteArray? = null
    private var disposed = false
    private var pausedByPrompt = false
    private var focusedSince: Long? = null

    /**
     * From Android 12, Recents can show the running app itself, not a picture of it. The activity
     * isn't paused and keeps the focus, so this broadcast is the only sign of it.
     */
    private val systemKeys = object : BroadcastReceiver() {
        private var registered = false

        override fun onReceive(context: Context, intent: Intent) {
            if (intent.getStringExtra("reason") in LEAVING) onLeave("left")
        }

        fun listen(on: Boolean) {
            if (on == registered) return
            registered = on
            val filter = IntentFilter(Intent.ACTION_CLOSE_SYSTEM_DIALOGS)
            when {
                !on -> activity.unregisterReceiver(this)
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ->
                    activity.registerReceiver(this, filter, Context.RECEIVER_NOT_EXPORTED)
                else -> @Suppress("UnspecifiedRegisterReceiverFlag") activity.registerReceiver(this, filter)
            }
        }
    }

    private inner class AndroidClock : VaultClock {
        private val boots = Settings.Global.getInt(activity.contentResolver, Settings.Global.BOOT_COUNT, 0).toLong()
        override fun elapsed() = SystemClock.elapsedRealtime()
        override fun boot() = boots
        override fun wall() = System.currentTimeMillis()
    }

    init {
        if (File(activity.noBackupFilesDir, "vault-clip").exists()) clip.value
    }

    // Activity

    fun onPause() {
        // Some phones pause the app while their biometric prompt is showing. Stopping still locks.
        if (biometrics.isPrompting) pausedByPrompt = true else onLeave("left")
    }

    fun onResume() {
        pausedByPrompt = false
    }

    /** If the app didn't come back with the end of the prompt, it was left in the meantime. */
    private fun onPromptClosed() {
        main.postDelayed({ if (pausedByPrompt && !disposed && !biometrics.isPrompting) onLeave("left") }, 1000)
    }

    fun onLeave(reason: String) {
        if (screen.isProtected) lock(reason, screen.raiseCover())
    }

    fun onFocusChanged(hasFocus: Boolean) {
        focusedSince = if (hasFocus) SystemClock.elapsedRealtime() else null
        if (clip.isInitialized()) clip.value.onFocusChanged(hasFocus)
    }

    fun onUserInteraction() {
        if (screen.isProtected) engine.touch()
    }

    fun clipboardHoldsSecret() = clip.value.holdsSecret()

    fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        systemKeys.listen(false)
        if (screen.isProtected) engine.lock()
        biometrics.cancel()
        main.removeCallbacks(idle)
        if (clip.isInitialized()) clip.value.dispose()
        if (worker.isInitialized()) {
            worker.value.execute { if (storage.isInitialized()) storage.value.close() }
            worker.value.shutdown()
        }
    }

    private fun lock(reason: String, coverId: Int = 0) {
        engine.lock()
        biometrics.cancel()
        main.removeCallbacks(idle)
        channel.invokeMethod("locked", mapOf("reason" to reason, "cover" to coverId))
    }

    private fun watchIdle() {
        main.removeCallbacks(idle)
        val left = engine.remaining()
        if (left == null) lock("idle") else main.postDelayed(idle, left)
    }

    private fun onClipChanged() {
        if (!disposed && screen.isProtected) channel.invokeMethod("clip", clipState())
    }

    private fun clipState(): Map<String, Any>? =
        if (!clip.isInitialized()) null
        else clip.value.state()?.let { (left, total) -> mapOf("left" to left, "total" to total) }

    // Channel

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "enter" -> {
                screen.protect()
                systemKeys.listen(true)
                return result.success(null)
            }
            "leave" -> {
                if (screen.isProtected) lock("manual")
                systemKeys.listen(false)
                screen.unprotect()
                return result.success(null)
            }
            "uncover" -> {
                screen.dropCover(call.argument<Int>("cover") ?: 0)
                return result.success(null)
            }
        }
        // Nothing in the vault can be used from a screen that isn't protected.
        if (!screen.isProtected) return result.error("locked", null, null)
        val ticket = engine.ticket()
        when (call.method) {
            "lock" -> {
                lock("manual")
                result.success(null)
            }
            "touch" -> {
                engine.touch()
                result.success(null)
            }
            "status" -> work(call, result) {
                val status = engine.status()
                mapOf(
                    "exists" to status.exists,
                    "unlocked" to status.unlocked,
                    "waitMs" to status.waitMs,
                    "biometrics" to status.biometrics,
                    "biometricsReset" to status.biometricsReset,
                    "passwordDue" to status.passwordDue,
                    "biometricKind" to biometrics.kind(),
                    "pendingBackup" to engine.hasPendingBackup,
                )
            }
            "clip" -> result.success(clipState())
            "clearClip" -> result.success(clip.value.clearNow().name.lowercase())
            "checkPassword" -> work(call, result) {
                val verdict = passwords.check(call.bytes("password"))
                mapOf("length" to verdict.length, "problem" to verdict.problem?.name?.lowercase(), "score" to verdict.score)
            }
            "create" -> work(call, result) {
                engine.create(ticket, call.bytes("password"))
                biometrics.deleteKey()
            }
            "unlock" -> work(call, result) { engine.unlock(ticket, call.bytes("password")) }
            "unlockWithBiometrics" -> unlockWithBiometrics(call, result, ticket)
            "cancelBiometrics" -> {
                biometrics.cancel()
                result.success(null)
            }
            "enableBiometrics" -> enableBiometrics(call, result, ticket)
            "disableBiometrics" -> work(call, result) {
                engine.settings(ticket) // Only from an open vault.
                engine.dropBiometrics(byAndroid = false)
                biometrics.deleteKey()
            }
            "entries" -> work(call, result, ticket) {
                mapOf("items" to engine.entries(ticket).map(::describe), "damaged" to engine.damagedCount(ticket), "rebuilt" to engine.wasRebuilt(ticket))
            }
            "check" -> work(call, result, ticket) { engine.check(ticket) }
            "deleteDamaged" -> work(call, result) { engine.deleteDamaged(ticket) }
            // Without the secret values: those are asked for one at a time.
            "view" -> work(call, result, ticket) {
                val item = engine.item(ticket, call.text("id"))
                val shown = item.fields.filterKeys { !it.secret }.map { (field, value) -> field.key to value.copyOf() }.toMap()
                item.wipe()
                shown
            }
            "reveal" -> {
                if (!activity.hasWindowFocus()) return result.error("locked", null, null)
                work(call, result, ticket) {
                    val item = engine.item(ticket, call.text("id"))
                    val value = item[Field.named(call.text("field"))]?.copyOf()
                    item.wipe()
                    value
                }
            }
            "edit" -> work(call, result, ticket) { engine.item(ticket, call.text("id")).fields.mapKeys { it.key.key } }
            "save" -> work(call, result) {
                engine.save(ticket, call.argument("id"), ItemType.named(call.text("type")), call.fields())
            }
            "import" -> work(call, result) { engine.import(ticket, ItemType.TEXT, call.fields()) }
            "delete" -> work(call, result) { engine.delete(ticket, call.text("id")) }
            // Taken and encrypted now, before the vault can lock. Only writing it has to wait its turn.
            "saveDraft" -> keepDraft(result, ticket, call.arguments) {
                VaultEngine.Draft(call.argument("id"), ItemType.named(call.text("type")), call.fields())
            }
            "dropDraft" -> keepDraft(result, ticket, null) { null }
            "draft" -> work(call, result, ticket) {
                engine.draft(ticket)?.let { draft ->
                    mapOf(
                        "id" to draft.id,
                        "type" to draft.type.name.lowercase(),
                        "fields" to draft.fields.mapKeys { it.key.key },
                    )
                }
            }
            "copy" -> copy(call, result, ticket)
            "generate" -> work(call, result) {
                VaultPassword.generate(
                    length = call.argument("length") ?: 0,
                    upper = call.argument("upper") ?: false,
                    lower = call.argument("lower") ?: false,
                    digits = call.argument("digits") ?: false,
                    symbols = call.argument("symbols") ?: false,
                    avoidAmbiguous = call.argument("avoidAmbiguous") ?: false,
                )
            }
            "settings" -> work(call, result, ticket) {
                val settings = engine.settings(ticket)
                mapOf(
                    "autoLock" to settings.autoLockSeconds,
                    "clear" to settings.clearSeconds,
                    "lockAfterCopy" to settings.lockAfterCopy,
                    "hideDetails" to settings.hideDetails,
                    "tapToReveal" to settings.tapToReveal,
                    "lastBackup" to engine.lastBackup(ticket),
                )
            }
            "changeSettings" -> work(call, result) {
                val settings = VaultSettings(
                    autoLockSeconds = call.argument("autoLock") ?: 0,
                    clearSeconds = call.argument("clear") ?: -1,
                    lockAfterCopy = call.argument("lockAfterCopy") ?: false,
                    hideDetails = call.argument("hideDetails") ?: false,
                    tapToReveal = call.argument("tapToReveal") ?: false,
                )
                engine.changeSettings(ticket, settings, call.argument("password"))
            }
            "changePassword" -> work(call, result) {
                engine.changePassword(ticket, call.bytes("password"), call.bytes("new"))
                biometrics.deleteKey()
            }
            "backup" -> createBackup(call, result, ticket)
            "pickBackup" -> openPicker(
                Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"),
                REQUEST_OPEN, result,
            )
            "openBackup" -> work(call, result, ticket) {
                engine.openBackup(ticket, call.bytes("password")).run {
                    mapOf(
                        "created" to created, "total" to total, "added" to added,
                        "identical" to identical, "conflicts" to conflicts,
                    )
                }
            }
            "mergeBackup" -> work(call, result) { engine.mergeBackup(ticket) }
            "replaceWithBackup" -> work(call, result) {
                engine.replaceWithBackup(ticket, call.bytes("password"), call.argument("replaceExisting") ?: false)
                    .also { biometrics.deleteKey() }
            }
            "dropBackup" -> {
                engine.dropBackup()
                result.success(null)
            }
            "destroy" -> work(call, result) {
                engine.destroy()
                biometrics.deleteKey()
            }
            else -> result.notImplemented()
        }
    }

    private fun MethodCall.bytes(name: String): ByteArray = argument(name) ?: fail(VaultError.INVALID)
    private fun MethodCall.text(name: String): String = argument(name) ?: fail(VaultError.INVALID)
    private fun MethodCall.fields(): Map<Field, ByteArray> =
        (argument<Map<String, ByteArray>>("fields") ?: fail(VaultError.INVALID)).mapKeys { Field.named(it.key) }

    private val Field.key get() = name.lowercase()

    private fun describe(entry: IndexEntry) = mapOf(
        "id" to entry.id,
        "type" to entry.type.name.lowercase(),
        "title" to entry.title,
        "detail" to entry.detail,
        "website" to entry.website,
        "updated" to entry.updated,
        "present" to entry.present.map { it.key },
    )

    /**
     * Runs [action] on the worker and answers on the main thread. With a [ticket], the answer is
     * withheld if the vault was locked in the meantime. Everything secret in the call and in the
     * answer is erased once it has been used.
     */
    private fun work(call: MethodCall?, result: MethodChannel.Result, ticket: Long? = null, action: () -> Any?) {
        worker.value.execute {
            val outcome = runCatching(action).map { if (it == Unit) null else it }
            erase(call?.arguments)
            main.post {
                if (disposed) return@post erase(outcome.getOrNull())
                val error = outcome.exceptionOrNull()
                when {
                    error != null -> result.report(error)
                    ticket != null && ticket != engine.ticket() -> result.error("locked", null, null)
                    else -> result.success(outcome.getOrNull()) // Encodes it before returning.
                }
                erase(outcome.getOrNull())
                if (engine.holdsSecrets) watchIdle() else main.removeCallbacks(idle)
            }
        }
    }

    /** Text crosses the channel only as bytes, alone or in maps. */
    private fun erase(value: Any?): Unit = when (value) {
        is ByteArray -> value.fill(0)
        is Map<*, *> -> value.values.forEach(::erase)
        else -> Unit
    }

    private fun MethodChannel.Result.report(error: Throwable) = when (error) {
        is VaultException -> error(error.error.name.lowercase(), null, error.waitMs)
        is OutOfMemoryError -> error("memory", null, null)
        is GeneralSecurityException -> error("biometrics", null, null)
        else -> error("storage", null, null)
    }

    private fun keepDraft(result: MethodChannel.Result, ticket: Long, secrets: Any?, draft: () -> VaultEngine.Draft?) {
        val held = runCatching { engine.holdDraft(ticket, draft()) }
        erase(secrets)
        held.exceptionOrNull()?.let { return result.report(it) }
        work(null, result) { engine.writeDraft() }
    }

    private fun copy(call: MethodCall, result: MethodChannel.Result, ticket: Long) {
        val andLock = call.argument<Boolean>("lock") == true
        worker.value.execute {
            val outcome = runCatching {
                val item = engine.item(ticket, call.text("id"))
                val value = item[Field.named(call.text("field"))]?.copyOf() ?: fail(VaultError.MISSING)
                item.wipe()
                value to engine.settings(ticket)
            }
            main.post {
                if (disposed) return@post
                outcome.exceptionOrNull()?.let { return@post result.report(it) }
                val (value, settings) = outcome.getOrThrow()
                val copied = ticket == engine.ticket() &&
                    runCatching { clip.value.copy(value, settings.clearSeconds) }.isSuccess
                value.fill(0)
                if (!copied) return@post result.error("clipboard", null, null)
                val locks = andLock || settings.lockAfterCopy
                if (locks) lock("copied") else watchIdle()
                result.success(locks)
            }
        }
    }

    // Biometrics

    private fun unlockWithBiometrics(call: MethodCall, result: MethodChannel.Result, ticket: Long) {
        val title = "Unlock Private Vault"
        prepare(result, ticket, title, "Use password", {
            biometrics.existingKey(engine.biometricNonce()) ?: run {
                engine.dropBiometrics(byAndroid = true)
                biometrics.deleteKey()
                null
            }
        }, "invalidated") { cipher -> work(call, result) { engine.unlockWithBiometrics(ticket, cipher) } }
    }

    private fun enableBiometrics(call: MethodCall, result: MethodChannel.Result, ticket: Long) {
        val password = call.bytes("password")
        prepare(result, ticket, "Turn on for Private Vault", "Cancel", {
            try {
                engine.allowBiometrics(ticket, password)
            } finally {
                password.fill(0)
            }
            engine.dropBiometrics(byAndroid = false) // Any earlier key is replaced.
            biometrics.newKey()
        }, "unsupported") { cipher -> work(call, result) { engine.enableBiometrics(ticket, cipher) } }
    }

    private fun prepare(
        result: MethodChannel.Result,
        ticket: Long,
        title: String,
        cancel: String,
        makeCipher: () -> Cipher?,
        missing: String,
        onReleased: (Cipher) -> Unit,
    ) {
        worker.value.execute {
            val outcome = runCatching(makeCipher)
            main.post {
                if (disposed) return@post
                outcome.exceptionOrNull()?.let { return@post result.report(it) }
                val cipher = outcome.getOrNull() ?: return@post result.error("biometrics", missing, null)
                if (ticket != engine.ticket()) return@post result.error("locked", null, null)
                biometrics.prompt(title, cancel, cipher, { onPromptClosed(); onReleased(it) }) { failure ->
                    onPromptClosed()
                    result.error("biometrics", failure.name.lowercase(), null)
                }
            }
        }
    }

    // Backup files

    private fun createBackup(call: MethodCall, result: MethodChannel.Result, ticket: Long) {
        val name = call.argument<String>("name")
        worker.value.execute {
            val outcome = runCatching {
                engine.createBackup(ticket, call.bytes("password"), call.bytes("backupPassword"))
            }
            erase(call.arguments)
            main.post {
                if (disposed) return@post
                outcome.exceptionOrNull()?.let { return@post result.report(it) }
                if (ticket != engine.ticket()) return@post result.error("locked", null, null)
                // Already encrypted, so the vault may lock while the picker is open.
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/octet-stream")
                    .putExtra(Intent.EXTRA_TITLE, name)
                if (openPicker(intent, REQUEST_SAVE, result)) backup = outcome.getOrNull()
            }
        }
    }

    private fun openPicker(intent: Intent, request: Int, result: MethodChannel.Result): Boolean {
        if (documentResult != null) {
            result.error("picker", null, null)
            return false
        }
        return try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, request)
            documentResult = result
            true
        } catch (_: ActivityNotFoundException) {
            result.error("picker", null, null)
            false
        }
    }

    fun onActivityResult(request: Int, resultCode: Int, data: Intent?): Boolean {
        if (request != REQUEST_SAVE && request != REQUEST_OPEN) return false
        val result = documentResult ?: run {
            // Android closed Cliply while the picker was open, and the prepared backup went with it.
            if (request == REQUEST_SAVE) data?.data?.takeIf { it.scheme == ContentResolver.SCHEME_CONTENT }?.let(::removeIfEmpty)
            return true
        }
        val bytes = backup
        documentResult = null
        backup = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        // A path instead would be opened with Cliply's own rights, even to its private files.
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) {
            result.error("storage", null, null)
            return true
        }
        work(null, result) {
            if (request == REQUEST_SAVE) {
                write(uri, bytes ?: fail(VaultError.STORAGE))
                runCatching { engine.backupSaved() } // The file is safe; only the date is missing.
                true
            } else {
                val file = try {
                    read(uri)
                } catch (e: VaultException) {
                    throw e
                } catch (_: Exception) {
                    fail(VaultError.STORAGE)
                }
                engine.offerBackup(file)
                mapOf("name" to nameOf(uri))
            }
        }
        return true
    }

    /** Success means that the file was read back from where it was saved and is identical. */
    private fun write(uri: Uri, bytes: ByteArray) {
        var opened = false
        try {
            val stream = activity.contentResolver.openOutputStream(uri, "wt") ?: throw IOException()
            opened = true
            stream.use { it.write(bytes) }
            if (!read(uri).contentEquals(bytes)) throw IOException()
        } catch (_: Throwable) { // Running out of memory while reading back counts too.
            // An incomplete file must not look like a usable backup. A file that was never opened
            // may be an older backup the person chose to replace, and is still good.
            if (opened) runCatching { DocumentsContract.deleteDocument(activity.contentResolver, uri) }
            else removeIfEmpty(uri)
            fail(VaultError.STORAGE)
        }
    }

    /** Removes the empty file the picker made, but never one that has something in it. */
    private fun removeIfEmpty(uri: Uri) {
        worker.value.execute {
            runCatching {
                if (read(uri).isEmpty()) DocumentsContract.deleteDocument(activity.contentResolver, uri)
            }
        }
    }

    private fun read(uri: Uri): ByteArray {
        val stream = activity.contentResolver.openInputStream(uri) ?: throw IOException()
        return stream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            var checked = false
            while (true) {
                val count = input.read(buffer)
                if (count == -1) break
                output.write(buffer, 0, count)
                if (output.size() > VaultBackup.MAX_BYTES) fail(VaultError.NOT_A_BACKUP)
                if (!checked && output.size() >= 64) {
                    if (!VaultBackup.startsLike(output.toByteArray())) fail(VaultError.NOT_A_BACKUP)
                    checked = true
                }
            }
            output.toByteArray()
        }
    }

    private fun nameOf(uri: Uri): String? = runCatching {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
    }.getOrNull()

    private companion object {
        const val REQUEST_SAVE = 4201
        const val REQUEST_OPEN = 4202

        /** Reasons Android gives when Home, Recents, the assistant or the lock screen opens. */
        val LEAVING = setOf("homekey", "recentapps", "assist", "lock")
    }
}
