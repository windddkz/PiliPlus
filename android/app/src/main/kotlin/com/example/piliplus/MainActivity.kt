package com.example.piliplus

import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.view.WindowManager.LayoutParams
import com.ryanheise.audioservice.AudioServiceActivity
import com.example.piliplus.official.OfficialPlayerPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.RenderMode
import io.flutter.plugin.common.MethodChannel
import java.util.Date
import java.util.Locale
import java.util.TimeZone

class MainActivity : AudioServiceActivity() {
    // Avoid retaining a portrait UI Surface beneath hybrid-composition video during rotation.
    override fun getRenderMode(): RenderMode =
        if (BuildConfig.OFFICIAL_AUDIO) RenderMode.texture else super.getRenderMode()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "piliplus/recommendation")
            .setMethodCallHandler { call, result ->
                if (call.method == "environment") {
                    val zone = TimeZone.getDefault()
                    val now = Date()
                    val minutes = zone.getOffset(now.time) / 60000
                    val offset = String.format(Locale.ROOT, "%s%02d:%02d",
                        if (minutes < 0) "-" else "+", kotlin.math.abs(minutes) / 60,
                        kotlin.math.abs(minutes) % 60)
                    result.success(mapOf(
                        "timezone" to zone.id,
                        "utcOffset" to offset,
                        "isDaylightTime" to zone.inDaylightTime(now)
                    ))
                } else {
                    result.notImplemented()
                }
            }
        if (!flutterEngine.plugins.has(OfficialPlayerPlugin::class.java)) {
            flutterEngine.plugins.add(OfficialPlayerPlugin())
        }
    }
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (AndroidHelper.isFoldable) {
            AndroidHelper.ToDart.onConfigurationChanged?.run()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        AndroidHelper.ToDart.onUserLeaveHint?.run()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration?) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        AndroidHelper.isPipMode = isInPictureInPictureMode
    }
}
