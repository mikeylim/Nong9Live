package com.nong9live.nong9live

import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nong9live/screen").setMethodCallHandler { call, result ->
            if (call.method == "grab") {
                grab(
                    Rect(call.argument("left")!!, call.argument("top")!!, call.argument("right")!!, call.argument("bottom")!!),
                    result,
                )
            } else {
                result.notImplemented()
            }
        }
    }

    /** A JPEG of [area] (in pixels) of what the app itself is showing, or null if it can't be read. */
    private fun grab(area: Rect, result: MethodChannel.Result) {
        val surface = findSurface(window.decorView)
        if (surface == null || !surface.holder.surface.isValid ||
            !area.intersect(0, 0, surface.width, surface.height) || area.isEmpty
        ) {
            result.success(null)
            return
        }
        val picture = Bitmap.createBitmap(area.width(), area.height(), Bitmap.Config.ARGB_8888)
        PixelCopy.request(surface, area, picture, { status ->
            if (status == PixelCopy.SUCCESS) {
                val out = ByteArrayOutputStream()
                picture.compress(Bitmap.CompressFormat.JPEG, 88, out)
                result.success(out.toByteArray())
            } else {
                result.success(null)
            }
            picture.recycle()
        }, Handler(Looper.getMainLooper()))
    }

    /** Where Flutter draws the app, the video included. */
    private fun findSurface(view: View): SurfaceView? {
        if (view is SurfaceView && view.visibility == View.VISIBLE) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) findSurface(view.getChildAt(i))?.let { return it }
        }
        return null
    }
}
