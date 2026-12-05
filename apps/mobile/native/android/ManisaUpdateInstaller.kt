package com.manisa.manisa_mobile

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.security.MessageDigest

class ManisaUpdateFileProvider : FileProvider()

internal class ManisaUpdateInstaller(private val activity: Activity) {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(
            messenger,
            "com.manisa/updates",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler(::handle)
    }

    private val cacheDirectory: File
        get() = File(activity.cacheDir, "signed-updates")

    @Suppress("DEPRECATION")
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                result.error("unsupported", "Android 9 or later is required", null)
                return
            }
            val flags = PackageManager.GET_SIGNING_CERTIFICATES
            val installed = activity.packageManager.getPackageInfo(activity.packageName, flags)
            when (call.method) {
                "info" -> result.success(
                    mapOf(
                        "package" to installed.packageName,
                        "version" to (installed.versionName ?: ""),
                        "build" to installed.longVersionCode,
                        "cache" to cacheDirectory.absolutePath,
                    ),
                )
                "install" -> openInstaller(call, installed, flags, result)
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error("update_failed", "The update could not be opened", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun openInstaller(
        call: MethodCall,
        installed: PackageInfo,
        flags: Int,
        result: MethodChannel.Result,
    ) {
        val build = call.argument<Number>("build")?.toLong()
        val size = call.argument<Number>("size")?.toLong()
        val version = call.argument<String>("version")
        val expectedDigest = call.argument<String>("sha256")
        val file = File(cacheDirectory, "update.apk").canonicalFile
        require(file.parentFile == cacheDirectory.canonicalFile && file.isFile)
        require(size != null && size in 1..157286400L && file.length() == size)
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        require(digest.digest().joinToString("") { "%02x".format(it) } == expectedDigest)
        val archive = requireNotNull(activity.packageManager.getPackageArchiveInfo(file.path, flags))
        val currentSigner = installed.signingInfo?.apkContentsSigners?.singleOrNull()
        val candidateSigner = archive.signingInfo?.apkContentsSigners?.singleOrNull()
        require(currentSigner != null && currentSigner == candidateSigner)
        require(archive.packageName == installed.packageName && archive.versionName == version)
        require(archive.longVersionCode == build && archive.longVersionCode > installed.longVersionCode)

        activity.runOnUiThread {
            try {
                if (!activity.packageManager.canRequestPackageInstalls()) {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${activity.packageName}"),
                        ),
                    )
                    result.success("permission")
                    return@runOnUiThread
                }
                val uri = FileProvider.getUriForFile(
                    activity,
                    "${activity.packageName}.manisa_updates",
                    file,
                )
                activity.startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                )
                result.success("installer")
            } catch (_: Exception) {
                result.error("installer_failed", "Android could not open the package installer", null)
            }
        }
    }
}
