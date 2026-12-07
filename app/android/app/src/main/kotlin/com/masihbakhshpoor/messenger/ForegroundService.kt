package com.masihbakhshpoor.messenger

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Foreground service (v0.2, 2026-12-07; quietened 2026-12-07):
 * keeps the app process — and the WebSocket inside it — alive while
 * the app is backgrounded, so incoming messages still arrive and can
 * post a local notification.
 *
 * No Firebase / FCM is involved: the socket is the app's own
 * connection to Masih's server, and the notifications are local
 * (`flutter_local_notifications`). FCM was explicitly declined by
 * the user (2026-12-07: "فعلاً همین‌جوری بمونه"), so there is no
 * Firebase code in the app at all — this service is the only way
 * background delivery works, and Android REQUIRES a foreground
 * service to show a persistent notification while it runs.
 *
 * As quiet as Android allows: IMPORTANCE_MIN channel (silent, no
 * badge, no sound/vibration), notification text is just the app
 * name, no timestamp, no heads-up. On Android 8+ the channel is
 * created once per channel id, so the demotion uses a NEW channel
 * id (`..._min`) — the old IMPORTANCE_LOW channel would otherwise
 * keep its old importance on an update install.
 *
 * Started/stopped from Dart through the `masih_messenger/foreground`
 * MethodChannel in MainActivity, only while logged in (started in
 * HomeShell, stopped on logout). START_STICKY so the system
 * restarts it if it is killed — the Dart side re-opens the socket
 * on reconnect.
 */
class ForegroundService : Service() {
    companion object {
        const val CHANNEL_ID = "masih_messenger_foreground_min"
        const val NOTIFICATION_ID = 1
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Masih Messenger",
                NotificationManager.IMPORTANCE_MIN,
            )
            channel.description = ""
            channel.setShowBadge(false)
            channel.setSound(null, null)
            channel.enableVibration(false)
            manager.createNotificationChannel(channel)
        }
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Masih Messenger")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .build()
        startForeground(NOTIFICATION_ID, notification)
        return START_STICKY
    }

    override fun onDestroy() {
        stopForeground(true)
        super.onDestroy()
    }
}
