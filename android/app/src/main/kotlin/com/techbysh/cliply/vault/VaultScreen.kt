package com.techbysh.cliply.vault

import android.app.Activity
import android.os.Build
import android.view.Gravity
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import com.techbysh.cliply.R
import io.flutter.embedding.android.FlutterActivity

/**
 * Keeps vault screens out of screenshots, recordings, casting and Recents, and hides them behind
 * a native cover from the moment Cliply is left until Flutter has drawn something else.
 */
class VaultScreen(private val activity: Activity) {
    private var cover: View? = null

    /** Identifies the current cover, so that a late "ready" can't remove a newer one. */
    var coverId = 0
        private set
    var isProtected = false
        private set

    /** Must run before the first vault frame is drawn. */
    fun protect() {
        if (isProtected) return
        isProtected = true
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        activity.window.decorView.filterTouchesWhenObscured = true
        hideFromOtherServices(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) activity.setRecentsScreenshotEnabled(false)
        secureSurface(true)
    }

    fun unprotect() {
        if (!isProtected) return
        isProtected = false
        activity.window.decorView.filterTouchesWhenObscured = false
        hideFromOtherServices(false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) activity.setRecentsScreenshotEnabled(true)
        secureSurface(false)
        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    /**
     * From Android 14, only accessibility services that Google Play accepts as made for people with
     * disabilities, such as TalkBack, can read or press anything in the vault.
     */
    private fun hideFromOtherServices(hide: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID)?.setAccessibilityDataSensitive(
            if (hide) View.ACCESSIBILITY_DATA_SENSITIVE_YES else View.ACCESSIBILITY_DATA_SENSITIVE_AUTO
        )
    }

    /**
     * Before Android 13, Flutter's drawing surface doesn't inherit the window's flag in screen
     * recordings. The flag is only read when the surface is created, so it is created again.
     */
    private fun secureSurface(secure: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) return
        val surface = findSurface(activity.window.decorView) ?: return
        surface.setSecure(secure)
        surface.visibility = View.INVISIBLE
        surface.visibility = View.VISIBLE
    }

    private fun findSurface(view: View): SurfaceView? = when (view) {
        is SurfaceView -> view
        is ViewGroup -> (0 until view.childCount).firstNotNullOfOrNull { findSurface(view.getChildAt(it)) }
        else -> null
    }

    fun raiseCover(): Int {
        coverId++
        if (cover == null) {
            val view = FrameLayout(activity).apply {
                setBackgroundResource(R.color.cliply_background)
                isClickable = true
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                val size = (72 * resources.displayMetrics.density).toInt()
                addView(
                    ImageView(activity).apply { setImageResource(R.mipmap.ic_launcher) },
                    FrameLayout.LayoutParams(size, size, Gravity.CENTER),
                )
            }
            (activity.window.decorView as ViewGroup).addView(
                view, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
            )
            cover = view
        }
        return coverId
    }

    fun dropCover(id: Int) {
        if (id != coverId) return
        cover?.let { (activity.window.decorView as ViewGroup).removeView(it) }
        cover = null
    }
}
