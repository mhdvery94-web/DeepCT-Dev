package id.go.brin.neutronct

import android.app.Activity
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Its own class, so it never clashes with a plugin that also uses FileProvider. */
class UpdateFileProvider : FileProvider()

/** The Android half of `lib/services/app_installer.dart`. */
object AppUpdates {
    private const val CHANNEL = "id.go.brin.neutronct/update"

    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                // The APK this app was installed from, which the patch builds on.
                "installedApk" -> result.success(activity.applicationInfo.sourceDir)

                "install" -> try {
                    install(activity, File(call.argument<String>("path")!!))
                    result.success(null)
                } catch (e: Exception) {
                    result.error("INSTALL_FAILED", e.message, null)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun install(activity: Activity, apk: File) {
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }
}
