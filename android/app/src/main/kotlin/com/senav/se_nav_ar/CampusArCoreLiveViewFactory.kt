package com.senav.se_nav_ar

import android.app.Activity
import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class CampusArCoreLiveViewFactory(
    private val activity: Activity,
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    private val views = linkedSetOf<CampusArCoreLiveView>()
    private var activityResumed = false

    override fun create(
        context: Context,
        viewId: Int,
        args: Any?,
    ): PlatformView {
        val liveView = CampusArCoreLiveView(
            activity = activity,
            context = context,
            messenger = messenger,
            viewId = viewId,
            onDisposed = { disposedView ->
                views.remove(disposedView)
            },
        )

        views.add(liveView)

        if (activityResumed) {
            liveView.resume()
        }

        return liveView
    }

    fun onResume() {
        activityResumed = true
        views.toList().forEach { it.resume() }
    }

    fun onPause() {
        activityResumed = false
        views.toList().forEach { it.pause() }
    }

    fun disposeAll() {
        activityResumed = false
        views.toList().forEach { it.dispose() }
        views.clear()
    }
}
