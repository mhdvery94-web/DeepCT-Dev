package id.go.brin.neutronct

import android.Manifest
import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "id.go.brin.neutronct/downloads"
        private const val PROGRESS_CHANNEL_ID = "deepct_downloads_progress"
        private const val COMPLETE_CHANNEL_ID = "deepct_downloads_complete"
        private const val REQ_POST_NOTIFICATIONS = 4109
        private const val COPY_BUFFER_BYTES = 256 * 1024
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureNotificationChannels()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensureNotificationPermission" -> {
                        val granted = ensureNotificationPermission()
                        result.success(granted)
                    }

                    "updateProgress" -> {
                        val id = call.argument<Int>("id") ?: 1001
                        val title = call.argument<String>("title") ?: "Mengunduh"
                        val filename = call.argument<String>("filename") ?: ""
                        val progress = call.argument<Int>("progress") ?: 0
                        val max = call.argument<Int>("max") ?: 100
                        val indeterminate = call.argument<Boolean>("indeterminate") ?: true
                        postProgressNotification(id, title, filename, progress, max, indeterminate)
                        result.success(true)
                    }

                    "saveToDownloads" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val filename = call.argument<String>("filename")
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        val notificationId = call.argument<Int>("notificationId") ?: 1001
                        val notifyTitle = call.argument<String>("notifyTitle") ?: "Unduhan selesai"
                        val notifyBody = call.argument<String>("notifyBody") ?: ""

                        if (sourcePath.isNullOrBlank() || filename.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath and filename are required", null)
                            return@setMethodCallHandler
                        }

                        // Copy on background thread so multi-GB ZIP transfers never block UI.
                        Thread {
                            try {
                                val saved = saveFileToPublicDownloads(
                                    sourcePath = sourcePath,
                                    requestedFilename = filename,
                                    mimeType = mimeType,
                                )
                                postCompletedNotification(
                                    notificationId = notificationId,
                                    title = notifyTitle,
                                    body = if (notifyBody.isNotBlank()) notifyBody else saved.displayPath,
                                    fileUri = saved.uri,
                                    mimeType = mimeType,
                                )
                                mainHandler.post {
                                    result.success(
                                        mapOf(
                                            "displayPath" to saved.displayPath,
                                            "filename" to saved.filename,
                                            "uri" to (saved.uri?.toString() ?: ""),
                                        )
                                    )
                                }
                            } catch (e: Exception) {
                                postErrorNotification(
                                    notificationId = notificationId,
                                    title = "Unduhan gagal",
                                    message = e.message ?: "Gagal menyimpan ke folder Download",
                                )
                                mainHandler.post {
                                    result.error("SAVE_FAILED", e.message, null)
                                }
                            }
                        }.start()
                    }

                    "showError" -> {
                        val id = call.argument<Int>("notificationId") ?: 1001
                        val title = call.argument<String>("title") ?: "Unduhan gagal"
                        val message = call.argument<String>("message") ?: ""
                        postErrorNotification(id, title, message)
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private data class SavedDownload(
        val displayPath: String,
        val filename: String,
        val uri: Uri?,
    )

    private fun notificationManager(): NotificationManager {
        return getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = notificationManager()
        val progressChannel = NotificationChannel(
            PROGRESS_CHANNEL_ID,
            "Progres Unduhan DeepCT-AI",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Menampilkan progres unduhan aktif pada status bar"
            setShowBadge(false)
        }
        val completeChannel = NotificationChannel(
            COMPLETE_CHANNEL_ID,
            "Unduhan Selesai DeepCT-AI",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Pemberitahuan saat berkas CSV/ZIP selesai disimpan ke folder Download"
        }
        nm.createNotificationChannel(progressChannel)
        nm.createNotificationChannel(completeChannel)
    }

    private fun ensureNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        val granted = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_POST_NOTIFICATIONS)
        }
        return granted
    }

    private fun canPostNotifications(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun postProgressNotification(
        id: Int,
        title: String,
        filename: String,
        progress: Int,
        max: Int,
        indeterminate: Boolean,
    ) {
        if (!canPostNotifications()) return
        ensureNotificationChannels()

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, PROGRESS_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val subtitle = if (!indeterminate && max > 0) {
            val pct = ((progress.toDouble() / max.toDouble()) * 100.0).toInt().coerceIn(0, 100)
            "$filename · $pct%"
        } else {
            filename
        }

        builder
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(max, progress, indeterminate)

        notificationManager().notify(id, builder.build())
    }

    private fun buildOpenPendingIntent(fileUri: Uri?, mimeType: String, requestCode: Int): PendingIntent {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val targetIntent = if (fileUri != null) {
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(fileUri, mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (viewIntent.resolveActivity(packageManager) != null) {
                viewIntent
            } else {
                Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
        } else {
            Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        }

        return PendingIntent.getActivity(this, requestCode, targetIntent, flags)
    }

    private fun postCompletedNotification(
        notificationId: Int,
        title: String,
        body: String,
        fileUri: Uri?,
        mimeType: String,
    ) {
        if (!canPostNotifications()) return
        ensureNotificationChannels()
        val nm = notificationManager()
        nm.cancel(notificationId)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, COMPLETE_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setOngoing(false)
            .setContentIntent(buildOpenPendingIntent(fileUri, mimeType, notificationId))

        nm.notify(notificationId, builder.build())
    }

    private fun postErrorNotification(notificationId: Int, title: String, message: String) {
        if (!canPostNotifications()) return
        ensureNotificationChannels()
        val nm = notificationManager()
        nm.cancel(notificationId)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, COMPLETE_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(android.R.drawable.stat_notify_error)
            .setContentTitle(title)
            .setContentText(message)
            .setAutoCancel(true)
            .setOngoing(false)

        nm.notify(notificationId, builder.build())
    }

    private fun saveFileToPublicDownloads(
        sourcePath: String,
        requestedFilename: String,
        mimeType: String,
    ): SavedDownload {
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists()) {
            throw IllegalStateException("Temporary file not found: $sourcePath")
        }

        val safeName = requestedFilename
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
            .trim()
            .ifEmpty { "deepct_download" }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }

            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Unable to create MediaStore Downloads entry")

            try {
                resolver.openOutputStream(uri, "w")?.use { output ->
                    FileInputStream(sourceFile).use { input ->
                        val buffer = ByteArray(COPY_BUFFER_BYTES)
                        while (true) {
                            val read = input.read(buffer)
                            if (read <= 0) break
                            output.write(buffer, 0, read)
                        }
                        output.flush()
                    }
                } ?: throw IllegalStateException("Unable to open Downloads output stream")

                val publishValues = ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }
                resolver.update(uri, publishValues, null, null)

                // Read back the actual display name in case MediaStore de-duplicated it (e.g. file (1).csv).
                var actualName = safeName
                resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)
                    ?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val col = cursor.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
                            if (col >= 0) {
                                actualName = cursor.getString(col) ?: safeName
                            }
                        }
                    }

                sourceFile.delete()
                return SavedDownload(
                    displayPath = "Download/$actualName",
                    filename = actualName,
                    uri = uri,
                )
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val downloadsDir = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )
            if (!downloadsDir.exists()) downloadsDir.mkdirs()

            var target = File(downloadsDir, safeName)
            if (target.exists()) {
                val dot = safeName.lastIndexOf('.')
                val stem = if (dot > 0) safeName.substring(0, dot) else safeName
                val ext = if (dot > 0) safeName.substring(dot) else ""
                var idx = 1
                while (target.exists()) {
                    target = File(downloadsDir, "${stem}_$idx$ext")
                    idx++
                }
            }

            FileInputStream(sourceFile).use { input ->
                FileOutputStream(target).use { output ->
                    val buffer = ByteArray(COPY_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            }
            sourceFile.delete()

            MediaScannerConnection.scanFile(
                this,
                arrayOf(target.absolutePath),
                arrayOf(mimeType),
                null,
            )

            return SavedDownload(
                displayPath = "Download/${target.name}",
                filename = target.name,
                uri = null,
            )
        }
    }
}
