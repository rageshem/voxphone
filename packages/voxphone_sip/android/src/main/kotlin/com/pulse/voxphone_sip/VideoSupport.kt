package com.pulse.voxphone_sip

import android.content.Context
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Where the call video is drawn: two Android surfaces (the other person, and a small view of the own camera). */
object VideoCore {
    @Volatile private var remoteSurf: Surface? = null
    @Volatile private var localSurf: Surface? = null

    fun remote(): Surface? = remoteSurf
    fun local(): Surface? = localSurf

    /** Called on the main thread when a video view gets or loses its surface. */
    fun surface(kind: String, s: Surface?) {
        if (kind == "local") localSurf = s else remoteSurf = s
        SipCore.worker.execute { try { SipCore.onWorker { SipCore.attachVideo() } } catch (_: Throwable) {} }
    }
}

class VideoViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val kind = ((args as? Map<*, *>)?.get("kind") as? String) ?: "remote"
        return VideoPlatformView(context, kind)
    }
}

class VideoPlatformView(ctx: Context, private val kind: String) : PlatformView, SurfaceHolder.Callback {
    private val sv = SurfaceView(ctx)

    init {
        if (kind == "local") sv.setZOrderMediaOverlay(true)      // the small self view stays above the big picture
        sv.holder.addCallback(this)
    }

    override fun getView(): View = sv

    override fun dispose() {
        sv.holder.removeCallback(this)
        VideoCore.surface(kind, null)
    }

    override fun surfaceCreated(holder: SurfaceHolder) {}

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        VideoCore.surface(kind, holder.surface)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        VideoCore.surface(kind, null)
    }
}
