package com.jenovatech.klippod.render

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

object CapCutRenderPlugin {
    private const val METHOD = "com.jenovatech.klippod/capcut_render"
    private const val EVENTS = "com.jenovatech.klippod/capcut_render_progress"

    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var progressSink: EventChannel.EventSink? = null

    fun register(flutterEngine: FlutterEngine, context: Context) {
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    progressSink = events
                }

                override fun onCancel(arguments: Any?) {
                    progressSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(true)
                    "render" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
                        val inputPath = args["inputPath"] as? String
                        val outputPath = args["outputPath"] as? String
                        if (inputPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                            result.error("ARG", "inputPath/outputPath required", null)
                            return@setMethodCallHandler
                        }
                        val req = CapCutRenderEngine.Request(
                            inputPath = inputPath,
                            outputPath = outputPath,
                            startMs = (args["startMs"] as? Number)?.toLong() ?: 0L,
                            endMs = (args["endMs"] as? Number)?.toLong() ?: 0L,
                            outWidth = (args["outWidth"] as? Number)?.toInt() ?: 1080,
                            outHeight = (args["outHeight"] as? Number)?.toInt() ?: 1920,
                            bitRate = (args["bitRate"] as? Number)?.toInt() ?: 8_000_000,
                            frameRate = (args["frameRate"] as? Number)?.toInt() ?: 30,
                            fitMode = (args["fitMode"] as? String) ?: "contain",
                        )
                        executor.execute {
                            try {
                                val engine = CapCutRenderEngine(context.applicationContext)
                                val out = engine.render(req) { p ->
                                    main.post {
                                        progressSink?.success(
                                            mapOf("progress" to p, "path" to outputPath),
                                        )
                                    }
                                }
                                main.post { result.success(out) }
                            } catch (e: Throwable) {
                                main.post {
                                    result.error("CAPCUT_RENDER", e.message, e.stackTraceToString())
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
