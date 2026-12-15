package com.tikum.tikum

import android.animation.ValueAnimator
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.time.Duration
import java.time.Instant

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splash ->
                if (!ValueAnimator.areAnimatorsEnabled()) {
                    splash.remove()
                    return@setOnExitAnimationListener
                }

                // Flutter's first frame can arrive before the dot finishes its bounce.
                val duration = splash.iconAnimationDuration?.toMillis()?.coerceAtLeast(0L) ?: 0L
                val remaining = splash.iconAnimationStart?.let { start ->
                    Duration.between(Instant.now(), start.plusMillis(duration)).toMillis()
                        .coerceIn(0L, duration)
                } ?: 0L
                // Android draws the animated icon on a surface of its own, which
                // ignores the splash view's alpha. The same mark as a plain view
                // takes its place once the animation ends, so the logo can fade
                // out before the app fades in.
                splash.postDelayed({
                    val icon = splash.iconView
                    val mark = ImageView(this).apply { setImageResource(R.drawable.launch_mark) }
                    if (icon != null) {
                        // The icon view is the visible circle, two thirds of the drawing.
                        val size = icon.width * 3 / 2
                        splash.addView(mark, FrameLayout.LayoutParams(size, size))
                        mark.x = icon.x - icon.width / 4f
                        mark.y = icon.y - icon.height / 4f
                        // A frame later, so the logo never blinks.
                        mark.postOnAnimation { icon.visibility = View.INVISIBLE }
                    }
                    mark.animate().alpha(0f).setStartDelay(50L).setDuration(250L)
                    splash.animate().alpha(0f).setStartDelay(300L).setDuration(200L)
                        .withEndAction { splash.remove() }
                }, remaining)
            }
        }

        // One channel per notification settings type, with the ids the API
        // sends as channelId (docs/backend/notifications.md § Push). Creating
        // an existing channel again does nothing, so this runs on every start.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channels = listOf(
                "session_updates" to "Session updates",
                "reminders" to "Reminders",
                "invitations" to "Invitations",
                "messages" to "Messages",
                "recommendations" to "Recommendations",
            ).map { (id, name) ->
                NotificationChannel(id, name, NotificationManager.IMPORTANCE_DEFAULT)
            }
            getSystemService(NotificationManager::class.java)
                .createNotificationChannels(channels)
        }
    }

    // The Android version for lib/core/copy_feedback.dart: Android 13+ shows
    // its own copy confirmation, so the app skips its "Link copied" toast.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tikum/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "sdkInt") {
                    result.success(Build.VERSION.SDK_INT)
                } else {
                    result.notImplemented()
                }
            }
    }
}
