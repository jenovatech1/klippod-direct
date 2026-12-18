package com.jenovatech.klippod

import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import com.jenovatech.klippod.render.CapCutRenderPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val importMethodChannel = "com.jenovatech.klippod/import"
    private val importEventChannel = "com.jenovatech.klippod/import_events"

    private var importEventSink: EventChannel.EventSink? = null
    private var pendingImport: Map<String, Any?>? = null
    private var lastHandledImportKey: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        try {
            System.loadLibrary("dartjni")
        } catch (_: Throwable) {
        }
        super.onCreate(savedInstanceState)
        handleImportIntent(intent, fromNewIntent = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleImportIntent(intent, fromNewIntent = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PortraitChannel(this, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "klippod/portrait"))
        val app = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.jenovatech.klippod/paths")
            .setMethodCallHandler { call, result ->
                try {
                    val path = when (call.method) {
                        "cache" -> app.cacheDir.path
                        "files" -> app.filesDir.path
                        "documents" -> app.getDir("flutter", Context.MODE_PRIVATE).path
                        "external" -> app.getExternalFilesDir(null)?.absolutePath
                        "externalCaches" -> app.externalCacheDirs.mapNotNull { it?.absolutePath }
                        "externalDirs" -> {
                            val type = when (val name = call.arguments as String?) {
                                null -> null
                                "dcim" -> android.os.Environment.DIRECTORY_DCIM
                                "downloads" -> android.os.Environment.DIRECTORY_DOWNLOADS
                                else -> name.replaceFirstChar { it.uppercaseChar() }
                            }
                            app.getExternalFilesDirs(type).mapNotNull { it?.absolutePath }
                        }
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(path)
                } catch (e: Exception) {
                    result.error("storage_unavailable", "Folder aplikasi tidak dapat diakses.", e.message)
                }
            }
        try {
            CapCutRenderPlugin.register(flutterEngine, applicationContext)
        } catch (t: Throwable) {
            android.util.Log.e("Klippod", "CapCutRenderPlugin register failed", t)
        }

        // Update APK Direct (saluran GitHub klippod-direct-releases — bukan yt-downloader).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "klippod_direct/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstallUpdates" -> result.success(canInstallUpdates())
                    "requestInstallPermission" -> requestInstallPermission(result)
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "path required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(installDirectApk(path))
                        } catch (e: Exception) {
                            result.error("install_failed", e.message ?: e.toString(), null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        val recovery by lazy { ProcessRecoveryStore(applicationContext) }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.jenovatech.klippod/recovery",
            StandardMethodCodec.INSTANCE,
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "beginOperation" -> result.success(recovery.beginOperation(call.arguments as? Map<*, *>))
                "updatePhase" -> result.success(recovery.updatePhase(call.arguments as? Map<*, *>))
                "finishOperation" -> result.success(recovery.finishOperation(call.arguments as? Map<*, *>))
                "consumeRecoveryNotice" -> result.success(recovery.consumeRecoveryNotice())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.jenovatech.klippod/device"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openWebLink" -> {
                    val uri = (call.arguments as? String)?.let(Uri::parse)
                    if (uri?.scheme != "https" || uri.host.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        } catch (_: SecurityException) {
                            result.success(false)
                        }
                    }
                }
                "getMemoryInfo" -> {
                    try {
                        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                        val mi = ActivityManager.MemoryInfo()
                        am.getMemoryInfo(mi)
                        val mb = 1024.0 * 1024.0
                        result.success(
                            mapOf(
                                "availMb" to mi.availMem / mb,
                                "totalMb" to mi.totalMem / mb,
                                "thresholdMb" to mi.threshold / mb,
                                "lowMemory" to mi.lowMemory,
                            )
                        )
                    } catch (e: Exception) {
                        result.error("MEMORY_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.jenovatech.klippod/share"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareToApp" -> {
                    val path = call.argument<String>("path")
                    val packageName = call.argument<String>("packageName")
                    if (path == null || packageName == null) {
                        result.error("INVALID_ARGS", "path and packageName required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val file = File(path)
                        if (!file.exists()) {
                            result.error("FILE_NOT_FOUND", "File tidak ditemukan: $path", null)
                            return@setMethodCallHandler
                        }

                        val uri: Uri = FileProvider.getUriForFile(
                            this,
                            "${this.packageName}.klippod_provider",
                            file
                        )

                        grantUriPermission(packageName, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)

                        val shareIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "video/*"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            clipData = ClipData.newUri(contentResolver, "Share Video", uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            setPackage(packageName)
                        }

                        startActivity(shareIntent)
                        result.success(null)
                    } catch (e: ActivityNotFoundException) {
                        result.error("APP_NOT_FOUND", "App $packageName tidak terinstall", null)
                    } catch (e: Exception) {
                        result.error("SHARE_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.jenovatech.klippod/webview_capture"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "capture" -> captureWebView(result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            importMethodChannel
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialImport" -> {
                    val payload = pendingImport
                    pendingImport = null
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            importEventChannel
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    importEventSink = events
                    pendingImport?.let {
                        events?.success(it)
                        pendingImport = null
                    }
                }

                override fun onCancel(arguments: Any?) {
                    importEventSink = null
                }
            }
        )
    }

    private fun handleImportIntent(intent: Intent?, fromNewIntent: Boolean) {
        if (intent == null) return
        val isThread =
            intent.getStringExtra("import_kind") == "thread" ||
                intent.data?.host == "import-thread"
        if (isThread) {
            handleThreadIntent(intent, fromNewIntent)
            return
        }
        val isClipBatch =
            intent.getStringExtra("import_kind") == "clips" ||
                intent.data?.host == "import-clips" ||
                Intent.ACTION_SEND_MULTIPLE == intent.action
        if (isClipBatch) {
            handleClipBatchIntent(intent, fromNewIntent)
            return
        }
        val uri = resolveVideoUri(intent) ?: return
        val key = "${intent.action}|$uri"
        if (key == lastHandledImportKey && !fromNewIntent) return
        lastHandledImportKey = key

        try {
            tryTakePersistablePermission(uri)
            val title = intent.getStringExtra(Intent.EXTRA_TITLE)
            val source = intent.getStringExtra("source") ?: "external"
            val copied = copyUriToImports(uri, title)
            val payload = mapOf(
                "kind" to "video",
                "path" to copied.absolutePath,
                "title" to (title ?: copied.name),
                "source" to source,
            )
            emitImport(payload)
        } catch (e: Exception) {
            emitImport(mapOf("error" to (e.message ?: "Gagal mengimpor video")))
        }
    }

    private fun handleThreadIntent(intent: Intent, fromNewIntent: Boolean) {
        val uri = resolveVideoUri(intent)
            ?: parcelableUriExtra(intent, Intent.EXTRA_STREAM)
        val key = "${intent.action}|thread|${uri ?: "none"}"
        if (key == lastHandledImportKey && !fromNewIntent) return
        lastHandledImportKey = key
        try {
            val title = intent.getStringExtra(Intent.EXTRA_TITLE) ?: "Clip Thread"
            val source = intent.getStringExtra("source") ?: "yt_downloader"
            val hooksJson = intent.getStringExtra("hooks_json")
                ?: intent.getStringExtra(Intent.EXTRA_TEXT)
            var path: String? = null
            if (uri != null) {
                tryTakePersistablePermission(uri)
                val copied = copyUriToImports(uri, title, ext = guessImportExt(uri, "mp3"))
                path = copied.absolutePath
            }
            emitImport(
                mapOf(
                    "kind" to "thread",
                    "path" to path,
                    "title" to title,
                    "source" to source,
                    "hooksJson" to hooksJson,
                    "youtubeUrl" to intent.getStringExtra("youtube_url"),
                    "transcript" to intent.getStringExtra("transcript"),
                ),
            )
        } catch (e: Exception) {
            emitImport(mapOf("error" to (e.message ?: "Gagal mengimpor clip thread")))
        }
    }

    private fun handleClipBatchIntent(intent: Intent, fromNewIntent: Boolean) {
        val uris = collectClipUris(intent)
        if (uris.isEmpty()) {
            // Bukan batch clip yang valid — coba single video.
            val uri = resolveVideoUri(intent) ?: return
            val key = "${intent.action}|$uri"
            if (key == lastHandledImportKey && !fromNewIntent) return
            lastHandledImportKey = key
            try {
                tryTakePersistablePermission(uri)
                val title = intent.getStringExtra(Intent.EXTRA_TITLE)
                val copied = copyUriToImports(uri, title)
                emitImport(
                    mapOf(
                        "kind" to "video",
                        "path" to copied.absolutePath,
                        "title" to (title ?: copied.name),
                        "source" to (intent.getStringExtra("source") ?: "external"),
                    ),
                )
            } catch (e: Exception) {
                emitImport(mapOf("error" to (e.message ?: "Gagal mengimpor video")))
            }
            return
        }

        val key = "${intent.action}|clips|${uris.size}|${uris.first()}"
        if (key == lastHandledImportKey && !fromNewIntent) return
        lastHandledImportKey = key

        try {
            val title = intent.getStringExtra(Intent.EXTRA_TITLE) ?: "Klip YouTube"
            val source = intent.getStringExtra("source") ?: "yt_downloader"
            val hooksJson = intent.getStringExtra("hooks_json")
                ?: intent.getStringExtra(Intent.EXTRA_TEXT)
            val paths = ArrayList<String>()
            for ((i, uri) in uris.withIndex()) {
                tryTakePersistablePermission(uri)
                val copied = copyUriToImports(uri, "${title}_${i}_${System.nanoTime()}")
                paths.add(copied.absolutePath)
            }
            val channelName = intent.getStringExtra("source_channel")
                ?: intent.getStringExtra("channel_name")
            emitImport(
                mapOf(
                    "kind" to "clips",
                    "paths" to paths,
                    "title" to title,
                    "source" to source,
                    "hooksJson" to hooksJson,
                    "youtubeUrl" to intent.getStringExtra("youtube_url"),
                    "sourceChannel" to channelName,
                    "channelName" to channelName,
                ),
            )
        } catch (e: Exception) {
            emitImport(mapOf("error" to (e.message ?: "Gagal mengimpor klip")))
        }
    }

    private fun collectClipUris(intent: Intent): List<Uri> {
        val out = ArrayList<Uri>()
        val clip = intent.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                val uri = clip.getItemAt(i).uri
                if (uri != null) out.add(uri)
            }
        }
        if (out.isEmpty()) {
            parcelableUriExtra(intent, Intent.EXTRA_STREAM)?.let { out.add(it) }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val list = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            if (list != null) {
                for (uri in list) {
                    if (uri != null && !out.contains(uri)) out.add(uri)
                }
            }
        } else {
            @Suppress("DEPRECATION")
            val list = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            if (list != null) {
                for (uri in list) {
                    if (!out.contains(uri)) out.add(uri)
                }
            }
        }
        return out
    }

    private fun emitImport(payload: Map<String, Any?>) {
        val sink = importEventSink
        if (sink != null) {
            sink.success(payload)
        } else {
            pendingImport = payload
        }
    }

    private fun resolveVideoUri(intent: Intent): Uri? {
        val stream = parcelableUriExtra(intent, Intent.EXTRA_STREAM)
        if (stream != null) return stream

        val videoUriExtra = intent.getStringExtra("video_uri")
        if (!videoUriExtra.isNullOrBlank()) {
            return Uri.parse(videoUriExtra)
        }

        val data = intent.data ?: return null
        val scheme = data.scheme?.lowercase()
        if (scheme == "klippod") {
            // Deep link klippod://import — video ada di extras.
            return parcelableUriExtra(intent, Intent.EXTRA_STREAM)
                ?: intent.getStringExtra("video_uri")?.let { Uri.parse(it) }
        }
        if (scheme == "content" || scheme == "file") {
            return data
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun parcelableUriExtra(intent: Intent, key: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Uri::class.java)
        } else {
            intent.getParcelableExtra(key) as? Uri
        }
    }

    private fun tryTakePersistablePermission(uri: Uri) {
        try {
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
        } catch (_: Exception) {
            // Grant sekali-pakai dari FileProvider tetap cukup untuk copy.
        }
    }

    private fun guessImportExt(uri: Uri, fallback: String): String {
        val fromPath = uri.lastPathSegment
            ?.substringAfterLast('.', "")
            ?.lowercase()
            ?.substringBefore('?')
        val allowed = setOf("mp4", "mov", "m4a", "mp3", "wav", "aac", "webm", "ogg")
        if (!fromPath.isNullOrBlank() && allowed.contains(fromPath)) return fromPath
        return fallback
    }

    private fun copyUriToImports(uri: Uri, title: String?, ext: String = "mp4"): File {
        val dir = File(filesDir, "imports").apply { mkdirs() }
        val base = (title ?: "import")
            .replace(Regex("[^A-Za-z0-9._-]"), "_")
            .take(48)
            .ifBlank { "import" }
        val out = File(dir, "import_${System.currentTimeMillis()}_$base.$ext")
        val input = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Tidak bisa membaca URI video (izin/grant hilang).")
        input.use { src ->
            FileOutputStream(out).use { dst -> src.copyTo(dst) }
        }
        if (!out.exists() || out.length() <= 0L) {
            throw IllegalStateException("File hasil import kosong.")
        }
        return out
    }

    private fun captureWebView(result: MethodChannel.Result) {
        val webView = findWebView(window.decorView)
        if (webView == null) {
            result.error("NO_WEBVIEW", "WebView tidak ditemukan.", null)
            return
        }
        if (webView.width <= 0 || webView.height <= 0) {
            result.error("NO_SIZE", "WebView belum layout.", null)
            return
        }
        try {
            webView.setLayerType(View.LAYER_TYPE_SOFTWARE, null)
            val bitmap = Bitmap.createBitmap(webView.width, webView.height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            canvas.drawColor(0xFF0B1220.toInt())
            webView.draw(canvas)
            if (!isMostlyDark(bitmap) || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                val out = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.PNG, 92, out)
                bitmap.recycle()
                result.success(out.toByteArray())
                return
            }
            val loc = IntArray(2)
            webView.getLocationInWindow(loc)
            val rect = Rect(loc[0], loc[1], loc[0] + webView.width, loc[1] + webView.height)
            PixelCopy.request(
                window,
                rect,
                bitmap,
                { copyResult ->
                    val out = ByteArrayOutputStream()
                    if (copyResult == PixelCopy.SUCCESS && !isMostlyDark(bitmap)) {
                        bitmap.compress(Bitmap.CompressFormat.PNG, 92, out)
                        bitmap.recycle()
                        result.success(out.toByteArray())
                    } else {
                        canvas.drawColor(0xFF0B1220.toInt())
                        webView.draw(canvas)
                        bitmap.compress(Bitmap.CompressFormat.PNG, 92, out)
                        bitmap.recycle()
                        result.success(out.toByteArray())
                    }
                },
                Handler(Looper.getMainLooper()),
            )
        } catch (e: Exception) {
            result.error("CAPTURE", e.message, null)
        }
    }

    private fun isMostlyDark(bitmap: Bitmap): Boolean {
        var dark = 0
        var n = 0
        val step = 18
        var y = 0
        while (y < bitmap.height) {
            var x = 0
            while (x < bitmap.width) {
                val c = bitmap.getPixel(x, y)
                val r = (c shr 16) and 0xFF
                val g = (c shr 8) and 0xFF
                val b = c and 0xFF
                if (r + g + b < 40) dark++
                n++
                x += step
            }
            y += step
        }
        return n > 0 && dark * 10 > n * 8
    }

    private fun findWebView(view: View): WebView? {
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                val found = findWebView(view.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    private val installSettingsRequest = 47216
    private var pendingInstallPermission: MethodChannel.Result? = null

    private fun canInstallUpdates(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun requestInstallPermission(result: MethodChannel.Result) {
        if (canInstallUpdates()) {
            result.success(true)
            return
        }
        if (pendingInstallPermission != null) {
            result.error("permission_busy", "Pengaturan izin masih terbuka.", null)
            return
        }
        pendingInstallPermission = result
        try {
            startActivityForResult(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
                installSettingsRequest,
            )
        } catch (e: Exception) {
            pendingInstallPermission = null
            result.error("settings_unavailable", "Pengaturan izin tidak dapat dibuka.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == installSettingsRequest && pendingInstallPermission != null) {
            val pending = pendingInstallPermission
            pendingInstallPermission = null
            // Android settings may return RESULT_CANCELED even after granting access.
            pending?.success(canInstallUpdates())
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun installDirectApk(path: String): String {
        val file = File(path)
        if (!file.exists()) {
            throw IllegalStateException("APK tidak ditemukan: $path")
        }
        if (!canInstallUpdates()) return "need_permission"
        val uri = FileProvider.getUriForFile(
            this,
            "${applicationContext.packageName}.klippod_provider",
            file,
        )
        startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
            },
        )
        return "ok"
    }
}
