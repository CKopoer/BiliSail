package dev.bilisail.bilisail

import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.FrameLayout
import androidx.annotation.RequiresApi

/** A sibling behind FlutterView. No platform-view controller or Android input target. */
@RequiresApi(29)
internal class LayeredVideoHost(
    private val activity: MainActivity,
    private val output: HdrVideoSurfaces.Output,
) : SurfaceHolder.Callback, AutoCloseable {
    private val parent = activity.findViewById<FrameLayout>(android.R.id.content)
    private val foreground = checkNotNull(activity.flutterSurface)
    private val video = SurfaceView(activity).apply {
        importantForAccessibility = SurfaceView.IMPORTANT_FOR_ACCESSIBILITY_NO
        isFocusable = false
        isClickable = false
    }

    // A fullscreen route can mount before the previous surface unmounts.
    private val owners = sortedMapOf<Long, android.graphics.Rect>()
    fun update(owner: Long, bounds: android.graphics.Rect?) {
        if (bounds == null) owners.remove(owner) else owners[owner] = bounds
        if (owners.isEmpty()) {
            close()
            return
        }
        val current = owners.getValue(owners.lastKey())
        place(current.left, current.top, current.width(), current.height())
    }

    fun place(left: Int, top: Int, width: Int, height: Int) {
        require(width > 0 && height > 0)
        if (output.underlayEnabled && video.parent != null) {
            // A paused decoder submits no new buffers to acknowledge resize.
            // Transform the existing SurfaceView in place instead. The Android
            // render thread applies its position and scale together.
            val initial = video.layoutParams as FrameLayout.LayoutParams
            video.pivotX = 0f
            video.pivotY = 0f
            video.translationX = (left - initial.leftMargin).toFloat()
            video.translationY = (top - initial.topMargin).toFloat()
            video.scaleX = width.toFloat() / initial.width
            video.scaleY = height.toFloat() / initial.height
            return
        }
        val params = FrameLayout.LayoutParams(width, height, Gravity.TOP or Gravity.LEFT)
        params.leftMargin = left
        params.topMargin = top
        if (video.parent == null) {
            video.translationX = 0f
            video.translationY = 0f
            video.scaleX = 1f
            video.scaleY = 1f
            video.holder.addCallback(this)
            parent.addView(video, 0, params)
            activity.showVideoLayer(this, true)
        } else {
            video.layoutParams = params
        }
    }

    fun details() = mapOf(
        "layered" to true,
        "foreground" to Integer.toHexString(System.identityHashCode(foreground)),
        "underlay" to Integer.toHexString(System.identityHashCode(video)),
        "foregroundValid" to foreground.holder.surface.isValid,
        "bounds" to listOf(video.left, video.top, video.width, video.height),
    )

    override fun surfaceCreated(holder: SurfaceHolder) = output.attach(0, video)
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) =
        output.attach(0, video)
    override fun surfaceDestroyed(holder: SurfaceHolder) = output.detach(0)
    override fun close() {
        owners.clear()
        video.holder.removeCallback(this)
        output.detach(0)
        parent.removeView(video)
        activity.showVideoLayer(this, false)
    }
}
