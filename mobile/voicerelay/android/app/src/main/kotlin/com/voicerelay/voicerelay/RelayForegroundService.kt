package com.voicerelay.voicerelay

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps the relay process alive while the phone is connected to the Mac and
 * owns the ongoing status notification. Uses the "connectedDevice" foreground
 * service type; if the OS/OEM refuses, it degrades to a plain notification so
 * the app still works.
 */
class RelayForegroundService : Service() {
    private var startedForeground = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                if (startedForeground) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    startedForeground = false
                }
                (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTIFICATION_ID)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val notification = buildNotification(
                    intent.getStringExtra(EXTRA_TITLE) ?: "VoiceRelay",
                    intent.getStringExtra(EXTRA_TEXT) ?: ""
                )
                val started = ensureForeground(notification, startId)
                return if (started) START_STICKY else START_NOT_STICKY
            }
            else -> {
                val started = ensureForeground(
                    buildNotification(
                        intent?.getStringExtra(EXTRA_TITLE) ?: "VoiceRelay",
                        intent?.getStringExtra(EXTRA_TEXT) ?: ""
                    ),
                    startId
                )
                return if (started) START_STICKY else START_NOT_STICKY
            }
        }
    }

    private fun ensureForeground(notification: Notification, startId: Int): Boolean {
        if (startedForeground) {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, notification)
            return true
        }
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            startedForeground = true
            true
        } catch (_: Throwable) {
            // OEM restriction or missing prerequisite: keep a plain notification
            // and let the Activity live without a foreground service.
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, notification)
            startedForeground = false
            stopSelf(startId)
            false
        }
    }

    private fun buildNotification(title: String, text: String): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "连接与录音状态", NotificationManager.IMPORTANCE_LOW)
                .apply { setShowBadge(false) }
        )
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val pending = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_tile_mic)
            .setOngoing(true)
            .setContentIntent(pending)
            .build()
    }

    companion object {
        private const val ACTION_START = "com.voicerelay.action.START_STATUS"
        private const val ACTION_UPDATE = "com.voicerelay.action.UPDATE_STATUS"
        private const val ACTION_STOP = "com.voicerelay.action.STOP_STATUS"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TEXT = "text"
        private const val CHANNEL_ID = "voicerelay_status"
        private const val NOTIFICATION_ID = 4401

        fun start(context: Context, title: String, text: String) {
            context.startForegroundService(intent(context, ACTION_START, title, text))
        }

        fun update(context: Context, title: String, text: String) {
            context.startService(intent(context, ACTION_UPDATE, title, text))
        }

        fun stop(context: Context) {
            context.startService(intent(context, ACTION_STOP, "", ""))
        }

        private fun intent(context: Context, action: String, title: String, text: String): Intent =
            Intent(context, RelayForegroundService::class.java).apply {
                this.action = action
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
            }
    }
}