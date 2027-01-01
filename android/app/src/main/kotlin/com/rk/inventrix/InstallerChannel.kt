package com.rk.inventrix

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import kotlin.concurrent.thread

/**
 * Installs an already downloaded update after checking that it is a newer
 * build of this application, signed with the same certificate. Android itself
 * asks the user to confirm.
 */
class InstallerChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, "com.rk.inventrix/installer")
        channel.setMethodCallHandler(this)
        onFailure = { code -> main.post { channel.invokeMethod("failed", code) } }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "freeBytes" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.success(null)
                } else {
                    result.success(
                        runCatching { android.os.StatFs(path).availableBytes }.getOrNull(),
                    )
                }
            }
            "canInstall" -> result.success(canInstall())
            "openSettings" -> openSettings(result)
            "install" -> {
                val path = call.argument<String>("path")
                val sha256 = call.argument<String>("sha256")
                val versionCode = call.argument<Number>("versionCode")?.toLong()
                if (path == null || sha256 == null || versionCode == null) {
                    result.error("failed", null, null)
                    return
                }
                // Reading and copying the package must not block the screen.
                thread {
                    val error = try {
                        install(File(path), sha256, versionCode)
                        null
                    } catch (refused: Refused) {
                        refused.code
                    } catch (failed: Exception) {
                        "failed"
                    }
                    main.post {
                        if (error == null) result.success(null) else result.error(error, null, null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private class Refused(val code: String) : Exception()

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            context.packageManager.canRequestPackageInstalls()

    private fun openSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + context.packageName),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
            } catch (error: Exception) {
                result.error("failed", null, null)
                return
            }
        }
        result.success(null)
    }

    private fun install(apk: File, sha256: String, versionCode: Long) {
        // Only files in the app's private storage.
        val private = context.filesDir.parentFile!!.canonicalPath + File.separator
        if (!apk.canonicalPath.startsWith(private)) throw Refused("failed")

        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        val sessionId = installer.createSession(params)
        var committed = false
        try {
            installer.openSession(sessionId).use { session ->
                // A private copy is checked, and it is the copy that is installed.
                val copy = File.createTempFile("update", ".apk", context.cacheDir)
                try {
                    val digest = MessageDigest.getInstance("SHA-256")
                    session.openWrite("base.apk", 0, apk.length()).use { out ->
                        apk.inputStream().use { input ->
                            copy.outputStream().use { kept ->
                                val buffer = ByteArray(64 * 1024)
                                while (true) {
                                    val read = input.read(buffer)
                                    if (read < 0) break
                                    digest.update(buffer, 0, read)
                                    out.write(buffer, 0, read)
                                    kept.write(buffer, 0, read)
                                }
                            }
                        }
                        session.fsync(out)
                    }
                    val actual = digest.digest().joinToString("") { "%02x".format(it) }
                    if (actual != sha256) throw Refused("hash")
                    verify(copy, versionCode)
                } finally {
                    copy.delete()
                }
                session.commit(statusReceiver(sessionId))
                committed = true
            }
        } finally {
            if (!committed) installer.abandonSession(sessionId)
        }
    }

    private fun statusReceiver(sessionId: Int) = PendingIntent.getBroadcast(
        context,
        sessionId,
        Intent(context, InstallStatusReceiver::class.java),
        // The system adds the result to this intent, so it must be mutable.
        // It names our own non-exported receiver.
        PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0),
    ).intentSender

    private fun verify(apk: File, versionCode: Long) {
        val manager = context.packageManager
        val update = archiveInfo(manager, apk) ?: throw Refused("package")
        val installed = installedInfo(manager)
        if (update.packageName != context.packageName) throw Refused("package")
        if (longVersion(update) != versionCode || versionCode <= longVersion(installed)) {
            throw Refused("version")
        }
        val current = signers(installed)
        if (current.isEmpty() || signers(update) != current) throw Refused("signer")
    }

    @Suppress("DEPRECATION")
    private val signatureFlags: Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
        } else {
            PackageManager.GET_SIGNATURES
        }

    @Suppress("DEPRECATION")
    private fun archiveInfo(manager: PackageManager, apk: File): PackageInfo? =
        manager.getPackageArchiveInfo(apk.path, signatureFlags)

    @Suppress("DEPRECATION")
    private fun installedInfo(manager: PackageManager): PackageInfo =
        manager.getPackageInfo(context.packageName, signatureFlags)

    @Suppress("DEPRECATION")
    private fun longVersion(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()

    /** SHA-256 of the current signing certificates. */
    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Set<String> {
        val modern = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            null
        }
        val certificates = modern ?: info.signatures ?: return emptySet()
        return certificates.map { certificate ->
            MessageDigest.getInstance("SHA-256").digest(certificate.toByteArray())
                .joinToString("") { "%02x".format(it) }
        }.toSet()
    }

    companion object {
        /** Reports a failure to the running app. */
        @Volatile
        var onFailure: ((String) -> Unit)? = null
    }
}
