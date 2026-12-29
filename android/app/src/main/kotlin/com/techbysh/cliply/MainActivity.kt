package com.techbysh.cliply

import android.app.Activity
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.view.View
import android.view.WindowInsetsController
import com.techbysh.cliply.vault.VaultBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.concurrent.thread

/**
 * Bridges the system share sheet, browser and document picker to Dart.
 *
 * The activity is `singleTask` so that text shared from other apps always reaches this
 * instance. A second instance would open the clip database twice and could corrupt it.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var vault: VaultBridge? = null
    private val pendingShares = ArrayDeque<Map<String, String?>>()
    private var documentResult: MethodChannel.Result? = null
    private var exportBytes: ByteArray? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        // A recreated activity, or one reopened from Recents, still carries the original
        // intent. It has already been handled.
        val replayed = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !replayed) receiveShare(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Before anything else opens on top of it.
        vault?.onLeave("left")
        if (receiveShare(intent)) channel?.invokeMethod("shareReceived", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(::onMethodCall)
        }
        vault = VaultBridge(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel?.setMethodCallHandler(null)
        channel = null
        vault?.dispose()
        vault = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // Private Vault: locks, and covers the screen, the moment Cliply stops being in front.

    override fun onPause() {
        vault?.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        vault?.onResume()
    }

    override fun onStop() {
        vault?.onLeave("left")
        super.onStop()
    }

    override fun onTopResumedActivityChanged(isTopResumedActivity: Boolean) {
        super.onTopResumedActivityChanged(isTopResumedActivity)
        // False when the other app in split screen is touched.
        if (isTopResumedActivity) vault?.onResume() else vault?.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        vault?.onFocusChanged(hasFocus)
    }

    override fun onUserInteraction() {
        super.onUserInteraction()
        vault?.onUserInteraction()
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takeShare" -> result.success(pendingShares.removeFirstOrNull())
            "shareText" -> shareText(call.argument<String>("text").orEmpty(), result)
            "openLink" -> openLink(call.argument<String>("url").orEmpty(), result)
            "exportFile" -> {
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/json")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                val bytes = call.argument<ByteArray>("bytes")
                if (launchPicker(intent, REQUEST_EXPORT, result)) exportBytes = bytes
            }
            "pickFile" -> {
                // Many file providers report .json files as generic binary, so the content
                // is validated after reading instead of being filtered here.
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                launchPicker(intent, REQUEST_IMPORT, result)
            }
            "systemConfirmsCopy" ->
                result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
            "clipboardHoldsSecret" -> result.success(vault?.clipboardHoldsSecret() == true)
            "applyAppearance" -> {
                applyAppearance(
                    call.argument<String>("mode").orEmpty(),
                    call.argument<Boolean>("dark") == true,
                    call.argument<Number>("background")?.toInt() ?: 0,
                )
                result.success(null)
            }
            "appVersion" -> {
                val info = packageManager.getPackageInfo(packageName, 0)
                @Suppress("DEPRECATION")
                result.success("${info.versionName} (${info.versionCode})")
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Matches the navigation bar to the theme on screen, and tells Android 12 and later which
     * theme the user chose so that the next launch screen uses it too.
     */
    private fun applyAppearance(mode: String, dark: Boolean, background: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            getSystemService(UiModeManager::class.java)?.setApplicationNightMode(
                when (mode) {
                    "light" -> UiModeManager.MODE_NIGHT_NO
                    "dark" -> UiModeManager.MODE_NIGHT_YES
                    else -> UiModeManager.MODE_NIGHT_AUTO // Follows the system setting.
                }
            )
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return
        @Suppress("DEPRECATION")
        window.navigationBarColor = background
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val light = WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(if (dark) 0 else light, light)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.run {
                val light = View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
                systemUiVisibility =
                    if (dark) systemUiVisibility and light.inv() else systemUiVisibility or light
            }
        }
    }

    /** Returns true if [intent] was a share, whether or not it was usable. */
    private fun receiveShare(intent: Intent?): Boolean {
        if (intent?.action != Intent.ACTION_SEND) return false
        val share = try {
            val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            when {
                text.isNullOrBlank() && intent.hasExtra(Intent.EXTRA_STREAM) ->
                    mapOf("error" to "Cliply can save text, but not files.")
                text.isNullOrBlank() ->
                    mapOf("error" to "There was no text to save.")
                text.length > MAX_SHARED_CHARS ->
                    mapOf("error" to "That text is too long for one clip.")
                else -> mapOf(
                    "text" to text,
                    "subject" to intent.getStringExtra(Intent.EXTRA_SUBJECT)?.take(MAX_SUBJECT_CHARS),
                )
            }
        } catch (_: RuntimeException) {
            // Another app can put anything in the extras, including unreadable parcels.
            mapOf("error" to "The shared text couldn’t be read.")
        }
        pendingShares.addLast(share)
        return true
    }

    private fun shareText(text: String, result: MethodChannel.Result) {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        val chooser = Intent.createChooser(send, null)
            .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(this, javaClass)))
        try {
            startActivity(chooser)
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("share", null, null)
        } catch (_: RuntimeException) {
            // Thrown when the text exceeds what Android can pass between apps.
            result.error("user", "This clip is too long to share. Copy it instead.", null)
        }
    }

    private fun openLink(url: String, result: MethodChannel.Result) {
        val uri = Uri.parse(url)
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") {
            result.error("link", null, null)
            return
        }
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("link", null, null)
        } catch (_: SecurityException) {
            result.error("link", null, null)
        }
    }

    private fun launchPicker(intent: Intent, request: Int, result: MethodChannel.Result): Boolean {
        if (documentResult != null) {
            result.error("user", "A file picker is already open.", null)
            return false
        }
        documentResult = result
        return try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, request)
            true
        } catch (_: ActivityNotFoundException) {
            documentResult = null
            result.error("user", "This device has no file picker.", null)
            false
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (vault?.onActivityResult(requestCode, resultCode, data) == true) return
        if (requestCode != REQUEST_EXPORT && requestCode != REQUEST_IMPORT) return
        val result = documentResult ?: return
        val bytes = exportBytes
        documentResult = null
        exportBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        // A path instead would be opened with Cliply's own rights, even to its private files.
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) {
            result.error("io", null, null)
            return
        }
        thread {
            val outcome: () -> Unit = try {
                if (requestCode == REQUEST_EXPORT) {
                    writeDocument(uri, bytes ?: throw IOException("nothing to write"))
                    ({ result.success(true) })
                } else {
                    val content = readDocument(uri)
                    if (content == null) {
                        ({ result.error("user", "That file is too large to be a Cliply backup.", null) })
                    } else {
                        ({ result.success(content) })
                    }
                }
            } catch (_: Exception) {
                ({ result.error("io", null, null) })
            }
            mainHandler.post(outcome)
        }
    }

    private fun writeDocument(uri: Uri, bytes: ByteArray) {
        try {
            val stream = contentResolver.openOutputStream(uri, "wt") ?: throw IOException("no stream")
            stream.use { it.write(bytes) }
        } catch (e: Exception) {
            // Do not leave a truncated file behind that looks like a valid backup.
            runCatching { DocumentsContract.deleteDocument(contentResolver, uri) }
            throw e
        }
    }

    private fun readDocument(uri: Uri): ByteArray? {
        val stream = contentResolver.openInputStream(uri) ?: throw IOException("no stream")
        return stream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                output.write(buffer, 0, read)
                if (output.size() > MAX_IMPORT_BYTES) return null
            }
            output.toByteArray()
        }
    }

    private companion object {
        const val CHANNEL = "cliply/platform"
        const val REQUEST_EXPORT = 4101
        const val REQUEST_IMPORT = 4102
        const val MAX_SHARED_CHARS = 200_000
        const val MAX_SUBJECT_CHARS = 200
        const val MAX_IMPORT_BYTES = 50 * 1024 * 1024
    }
}
