package dev.gnm.rdbg_app

import android.Manifest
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
 * Keeps the process alive while a device is connected, and says so in a
 * notification that can end the connection.
 */
class ConnectionService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == DISCONNECT) {
            Host.requestDisconnect()
            return START_NOT_STICKY
        }
        val name = device
        if (name == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        val notification = notification(name)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTIFICATION, notification)
        }
        return START_NOT_STICKY
    }

    /** Swiping the app away is a way to say that the work is done. */
    override fun onTaskRemoved(rootIntent: Intent?) = Host.requestDisconnect()

    private fun notification(name: String): Notification {
        val channel = NotificationChannel(CHANNEL, getString(R.string.channel_connection), NotificationManager.IMPORTANCE_LOW)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        val open = PendingIntent.getActivity(
            this, 0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val disconnect = PendingIntent.getService(
            this, 0,
            Intent(this, ConnectionService::class.java).setAction(DISCONNECT),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(R.string.connected_to, name))
            .setContentText(getString(R.string.connected_detail))
            .setContentIntent(open)
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .addAction(Notification.Action.Builder(null, getString(R.string.disconnect), disconnect).build())
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                }
            }
            .build()
    }

    companion object {
        private const val CHANNEL = "connection"
        private const val NOTIFICATION = 1
        private const val DISCONNECT = "dev.gnm.rdbg_app.DISCONNECT"

        /** The connected device, while there is one. */
        private var device: String? = null
        private var asked = false

        /**
         * [done] gets `visible`, `hidden` when the operator does not allow
         * notifications, or `unprotected` when Android does not let the service run.
         */
        fun start(context: Context, name: String, done: (String) -> Unit) {
            device = name
            if (!isAllowed(context)) return done("unprotected")
            update(context)
            val needsPermission = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !asked
            asked = true
            val answer = {
                val manager = context.getSystemService(NotificationManager::class.java)
                done(if (manager.areNotificationsEnabled()) "visible" else "hidden")
            }
            if (!needsPermission) return answer()
            Host.request(context, listOf(Manifest.permission.POST_NOTIFICATIONS)) {
                // A notification from before the permission stays hidden.
                update(context)
                answer()
            }
        }

        fun stop(context: Context) {
            device = null
            context.stopService(Intent(context, ConnectionService::class.java))
        }

        /**
         * Start the service if a device is connected. Android refuses that while the
         * app is in the background, so it is repeated when the app comes to the front.
         */
        fun update(context: Context) {
            if (device == null || !isAllowed(context)) return
            try {
                context.startService(Intent(context, ConnectionService::class.java))
            } catch (_: IllegalStateException) {
                // In the background.
            }
        }

        /** The simulated device works without the permission, this service does not. */
        private fun isAllowed(context: Context) =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                Host.isGranted(context, Manifest.permission.BLUETOOTH_CONNECT)
    }
}
