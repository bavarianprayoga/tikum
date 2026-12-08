package com.tikum.tikum

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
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
}
