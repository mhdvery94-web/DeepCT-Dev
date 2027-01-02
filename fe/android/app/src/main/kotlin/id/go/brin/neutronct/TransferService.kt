package id.go.brin.neutronct

import android.app.Activity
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
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the app's network alive while a transfer runs.
 *
 * The transfer itself stays in Dart. Without a foreground service, Android 15
 * closes the connections of an app that is not on screen after a few seconds.
 * `lib/services/transfer_guard.dart` starts and stops it.
 */
class TransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = notification(intent?.getStringExtra(EXTRA_TITLE).orEmpty())
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: IllegalStateException) {
            // Android refuses once the six hours are used up. The transfer then
            // works as it did before, while the app is open.
            stopSelf()
            return START_NOT_STICKY
        }
        if (wakeLock == null) {
            wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "deepct:transfer")
                .apply { acquire(MAX_DURATION_MS) }
        }
        // The Dart side is gone if Android kills the process, so there is
        // nothing to restart for.
        return START_NOT_STICKY
    }

    /** Android 15 allows six hours a day for this type of service. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    private fun notification(title: String): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Transfer", NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) },
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return builder
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle(title)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val CHANNEL = "id.go.brin.neutronct/transfer"
        private const val CHANNEL_ID = "deepct_transfer"
        private const val NOTIFICATION_ID = 4110
        private const val EXTRA_TITLE = "title"
        private const val MAX_DURATION_MS = 6 * 60 * 60 * 1000L

        fun register(activity: Activity, messenger: BinaryMessenger) {
            MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
                val service = Intent(activity, TransferService::class.java)
                when (call.method) {
                    // Not startForegroundService(): that one crashes the app when
                    // a short transfer stops the service before it has started.
                    "start" -> try {
                        activity.startService(service.putExtra(EXTRA_TITLE, call.argument<String>("title")))
                        result.success(null)
                    } catch (e: IllegalStateException) {
                        // The app is already in the background.
                        result.error("NOT_STARTED", e.message, null)
                    }

                    "stop" -> {
                        activity.stopService(service)
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }
}
