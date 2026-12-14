package com.example.forage

import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    private val updatePermissionRequest = 5411
    private var pendingPermission: MethodChannel.Result? = null
    private val updateApk: File get() = File(cacheDir, "forage-updates/Forage-Zouhour.apk")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Avoid exposing workshop data or credentials through task-switcher
        // previews and ordinary Android screenshots.
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "forage/production_ticket")
            .setMethodCallHandler { call, result ->
                if (call.method != "sharePng") {
                    result.notImplemented()
                } else {
                    val name = call.argument<String>("name")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (name == null || !name.matches(Regex("[0-9a-f]{32}")) ||
                        bytes == null || bytes.isEmpty() || bytes.size > 8 * 1024 * 1024) {
                        result.error("ticket", "Ticket invalide.", null)
                    } else {
                        try {
                            val directory = File(cacheDir, "forage-tickets")
                            if (!directory.isDirectory && !directory.mkdirs()) {
                                error("Dossier de tickets indisponible.")
                            }
                            val file = File(directory, "OP-${name.take(12).uppercase()}.png")
                            file.writeBytes(bytes)
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                            val share = Intent(Intent.ACTION_SEND).apply {
                                type = "image/png"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                clipData = ClipData.newRawUri("Ticket de production", uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(share, "Partager le ticket"))
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("ticket", "Impossible de partager le ticket.", null)
                        }
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "forage/android_updates")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installedVersionCode" -> result.success(
                        PackageInfoCompat.getLongVersionCode(packageManager.getPackageInfo(packageName, 0)),
                    )
                    "requestInstallPermission" -> requestUpdatePermission(result)
                    "prepareUpdate" -> {
                        val apk = updateApk
                        val directory = apk.parentFile!!
                        if (directory.isDirectory || directory.mkdirs()) {
                            result.success(apk.absolutePath)
                        } else {
                            result.error("cache", "Dossier de mise à jour indisponible.", null)
                        }
                    }
                    "installUpdate" -> {
                        val version = call.arguments as? Number
                        if (version != null) installUpdate(version.toLong(), result)
                        else result.error("version", "Version invalide.", null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun canInstallUpdates(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    @Suppress("DEPRECATION")
    private fun requestUpdatePermission(result: MethodChannel.Result) {
        if (canInstallUpdates()) {
            result.success(true)
            return
        }
        if (pendingPermission != null) {
            result.success(false)
            return
        }
        pendingPermission = result
        try {
            startActivityForResult(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
                updatePermissionRequest,
            )
        } catch (_: Exception) {
            pendingPermission = null
            result.success(false)
        }
    }

    @Deprecated("Deprecated by Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == updatePermissionRequest) {
            val result = pendingPermission
            pendingPermission = null
            result?.success(canInstallUpdates())
        }
    }

    private fun installUpdate(versionCode: Long, result: MethodChannel.Result) {
        val apk = updateApk
        Thread {
            val error = try {
                validateUpdate(apk, versionCode)
            } catch (_: Exception) {
                "package"
            }
            runOnUiThread {
                if (error != null) {
                    result.error(error, "Le fichier ne peut pas mettre à jour Forage Zouhour.", null)
                    return@runOnUiThread
                }
                try {
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                    startActivity(Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    })
                    result.success(null)
                } catch (_: Exception) {
                    result.error("installer", "L’installateur Android est indisponible.", null)
                }
            }
        }.start()
    }

    @Suppress("DEPRECATION")
    private fun validateUpdate(apk: File, expectedCode: Long): String? {
        if (!canInstallUpdates()) return "permission"
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val installed = packageManager.getPackageInfo(packageName, flags)
        val candidate = packageManager.getPackageArchiveInfo(apk.path, flags) ?: return "package"
        val candidateCode = PackageInfoCompat.getLongVersionCode(candidate)
        if (candidate.packageName != packageName || candidateCode != expectedCode ||
            candidateCode <= PackageInfoCompat.getLongVersionCode(installed)) return "version"
        val installedSignatures = signatures(installed)
        if (installedSignatures.isEmpty() || signatures(candidate) != installedSignatures) {
            return "signature"
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun signatures(info: PackageInfo): Set<Signature> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners?.toSet().orEmpty()
        } else {
            info.signatures?.toSet().orEmpty()
        }
}
