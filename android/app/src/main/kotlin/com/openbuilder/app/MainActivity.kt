package com.openbuilder.app

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.webkit.MimeTypeMap
import android.webkit.WebView
import androidx.core.content.FileProvider
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewFeature
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {

    private val channel = "com.openbuilder.app/font_weight"
    private val filesChannel = "com.openbuilder.app/files"
    private val passkeyChannel = "com.openbuilder.app/passkey"
    private val keepaliveChannel = "com.openbuilder.app/keepalive"
    private val settingsChannel = "com.openbuilder.app/settings"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getFontWeight" -> {
                        try {
                            val weight = getSystemFontWeight()
                            result.success(weight)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, filesChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val srcPath = call.argument<String>("srcPath")
                        val displayName = call.argument<String>("displayName")
                        val mimeType = call.argument<String>("mimeType")
                        if (srcPath == null || displayName == null) {
                            result.error("invalid_args", "missing srcPath or displayName", null)
                        } else {
                            try {
                                result.success(saveToDownloads(srcPath, displayName, mimeType))
                            } catch (e: Exception) {
                                result.error("save_failed", e.message, null)
                            }
                        }
                    }
                    "openFile" -> {
                        val uri = call.argument<String>("uri")
                        val displayName = call.argument<String>("displayName")
                        val mimeType = call.argument<String>("mimeType")
                        if (uri == null) {
                            result.error("invalid_args", "missing uri", null)
                        } else {
                            try {
                                openFile(uri, resolveMimeType(displayName ?: "", mimeType, "*/*") ?: "*/*")
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("open_failed", e.message, null)
                            }
                        }
                    }
                    "canInstallPackages" -> {
                        result.success(canInstallPackages())
                    }
                    "openInstallSettings" -> {
                        try {
                            openInstallSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("settings_failed", e.message, null)
                        }
                    }
                    "installApk" -> {
                        val filePath = call.argument<String>("filePath")
                        if (filePath == null) {
                            result.error("invalid_args", "missing filePath", null)
                        } else {
                            try {
                                installApk(filePath)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("install_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, passkeyChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enableForAttachedWebViews" -> result.success(enableWebAuthnForAttachedWebViews())
                    else -> result.notImplemented()
                }
            }
        val keepalive = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, keepaliveChannel)
        keepalive.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val count = call.argument<Int>("count") ?: 1
                    try {
                        startForegroundService(
                            Intent(this, KeepaliveService::class.java)
                                .putExtra(KeepaliveService.EXTRA_COUNT, count)
                        )
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("start_failed", e.message, null)
                    }
                }
                "updateCount" -> {
                    val count = call.argument<Int>("count") ?: 1
                    try {
                        startService(
                            Intent(this, KeepaliveService::class.java)
                                .putExtra(KeepaliveService.EXTRA_COUNT, count)
                        )
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("update_failed", e.message, null)
                    }
                }
                "stop" -> {
                    try {
                        stopService(Intent(this, KeepaliveService::class.java))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("stop_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        KeepaliveChannels.attach(keepalive)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, settingsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAppDetails" -> {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$packageName")
                                )
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        KeepaliveChannels.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /// Enables WebAuthn (passkeys) for every WebView currently attached to this
    /// activity's view tree, via Credential Manager (app identity + Digital
    /// Asset Links). Returns "ok", "no_view" (retry later) or "unsupported".
    private fun enableWebAuthnForAttachedWebViews(): String {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_AUTHENTICATION)) {
            Log.w(TAG, "WebView WEB_AUTHENTICATION not supported; passkeys unavailable")
            return "unsupported"
        }
        val decor = window?.decorView ?: return "no_view"
        var applied = 0
        forEachWebView(decor) { webView ->
            WebSettingsCompat.setWebAuthenticationSupport(
                webView.settings,
                WebSettingsCompat.WEB_AUTHENTICATION_SUPPORT_FOR_APP
            )
            applied++
        }
        return if (applied > 0) "ok" else "no_view"
    }

    private fun forEachWebView(view: View, visit: (WebView) -> Unit) {
        if (view is WebView) visit(view)
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) forEachWebView(view.getChildAt(i), visit)
        }
    }

    /// Save [srcPath] into the public Download folder via MediaStore.
    /// No permission needed.
    /// [mimeType] (optional) explicit MIME; when it is generic the extension
    /// wins — see [resolveMimeType].
    private fun saveToDownloads(srcPath: String, displayName: String, mimeType: String?): String {
        val src = File(srcPath)
        if (!src.exists()) throw java.io.FileNotFoundException("源文件不存在: $srcPath")
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            resolveMimeType(displayName, mimeType)?.let {
                put(MediaStore.MediaColumns.MIME_TYPE, it)
            }
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw RuntimeException("无法在 Download 创建文件")
        var success = false
        try {
            resolver.openOutputStream(uri)?.use { out ->
                FileInputStream(src).use { it.copyTo(out) }
            } ?: throw RuntimeException("无法打开输出流")
            success = true
        } finally {
            if (success) {
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } else {
                resolver.delete(uri, null, null)
            }
        }
        return uri.toString()
    }

    private fun openFile(uriString: String, mimeType: String) {
        val uri = Uri.parse(uriString)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeType)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, null))
    }

    private fun canInstallPackages(): Boolean {
        return packageManager.canRequestPackageInstalls()
    }

    private fun openInstallSettings() {
        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
            data = Uri.parse("package:$packageName")
        }
        startActivity(intent)
    }

    private fun installApk(filePath: String) {
        val file = File(filePath)
        if (!file.exists()) throw java.io.FileNotFoundException("APK not found: $filePath")
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    /// Resolve the MIME type used when saving/opening [displayName].
    ///
    /// Priority: an explicit [mimeType], unless it is generic ([GENERIC_MIMES])
    /// and the extension maps to a trusted concrete type ([SAFE_OVERRIDE_MIMES]),
    /// in which case the extension-derived value wins; otherwise derive from
    /// the file extension; finally fall back to [fallback] (default null).
    /// Returning null lets callers omit the MIME type; MediaStore would
    /// otherwise append the MIME type's extension to the display name
    /// (e.g. `foo.log` + `text/plain` -> `foo.log.txt`).
    ///
    /// The server serves every text file as `text/plain` regardless of the
    /// real extension, so without the override MediaStore would rename
    /// `index.html` to `index.html.txt`.
    private fun resolveMimeType(displayName: String, mimeType: String?, fallback: String? = null): String? {
        val ext = displayName.substringAfterLast('.', "").lowercase()
        val fromExt = if (ext.isEmpty()) null
        else MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)?.lowercase()
        if (mimeType != null && mimeType.lowercase() in GENERIC_MIMES &&
            fromExt != null && fromExt in SAFE_OVERRIDE_MIMES &&
            !fromExt.equals(mimeType, ignoreCase = true)
        ) {
            return fromExt
        }
        if (!mimeType.isNullOrEmpty()) return mimeType
        if (!fromExt.isNullOrEmpty()) return fromExt
        return fallback
    }

    /// Attempt to read the system font weight.
    /// Returns an Int (100-900) or null.
    private fun getSystemFontWeight(): Int? {
        // Method 1: Xiaomi/HyperOS stores font weight in Settings.System.
        try {
            val weight = android.provider.Settings.System.getInt(
                contentResolver,
                "font_weight",
                -1
            )
            if (weight in 100..900) {
                Log.d(TAG, "method1 Settings.System font_weight = $weight")
                return weight
            }
            Log.d(TAG, "method1 Settings.System font_weight = $weight (out of range)")
        } catch (e: Exception) {
            Log.d(TAG, "method1 Settings.System font_weight threw: ${e.message}")
        }

        // Method 2: Read from Typeface.DEFAULT weight field (Android 12+).
        // Use javaClass directly (not superclass) to access Typeface's own
        // weight field. FW-2: superclass pointed to Object which has no weight.
        try {
            val typeface = android.graphics.Typeface.DEFAULT
            val field = typeface.javaClass.getDeclaredField("weight")
            field.isAccessible = true
            val w = field.getInt(typeface)
            if (w in 100..900) {
                Log.d(TAG, "method2 Typeface.DEFAULT.weight = $w")
                return w
            }
            Log.d(TAG, "method2 Typeface.DEFAULT.weight = $w (out of range)")
        } catch (e: Exception) {
            Log.d(TAG, "method2 Typeface.DEFAULT.weight threw: ${e.message}")
        }

        Log.d(TAG, "no system font weight found → null")
        return null
    }

    companion object {
        private const val TAG = "OpenBuilder/FontWeight"

        /// MIME types that carry no specificity beyond "some bytes" (matches
        /// AOSP's own generic set; see [resolveMimeType]).
        private val GENERIC_MIMES = setOf("text/plain", "application/octet-stream")

        /// Extension-derived MIME types trusted to outrank a generic explicit
        /// value: exact mappings with broadly available app handlers (csv is
        /// kept for the exact mapping; its handler coverage is sparser).
        /// Deliberately narrow — the framework's ext→mime map is web-oriented
        /// and mislabels source code (`.ts` -> `video/mp2ts`) or maps to
        /// handler-less types (`text/markdown`), so every other extension
        /// keeps the generic value.
        private val SAFE_OVERRIDE_MIMES = setOf(
            "text/html", "text/csv", "text/xml",
            "application/json", "application/xml",
            "image/svg+xml", "application/pdf", "application/zip",
        )
    }
}
