package com.jenovatech.klippod

import android.app.Activity
import ai.onnxruntime.*
import io.flutter.plugin.common.MethodChannel
import java.io.*
import java.nio.FloatBuffer
import java.util.concurrent.atomic.AtomicBoolean

class PortraitChannel(private val activity: Activity, private val channel: MethodChannel) {
    private val busy = AtomicBoolean(false)
    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "mask") result.notImplemented()
            else if (!busy.compareAndSet(false,true)) result.error("busy","Sedang memproses klip lain",null)
            else Thread {
                try {
                    val source = File(call.argument<String>("source")!!).canonicalFile
                    require(source.parentFile!!.parentFile == activity.cacheDir.canonicalFile &&
                        source.parentFile!!.name.startsWith("portrait") && source.name=="frames.rgb")
                    process(source)
                    activity.runOnUiThread { result.success(null) }
                } catch (e: Throwable) {
                    activity.runOnUiThread { result.error("mask","Gagal memisahkan orang. Periksa ruang dan memori.",null) }
                } finally { busy.set(false) }
            }.start()
        }
    }

    private fun process(file: File) {
        val n = 192*192
        val count = (file.length()/(3*n)).toInt()
        require(count>0)
        val env = OrtEnvironment.getEnvironment()
        val rgb = ByteArray(3*n)
        val input = FloatArray(3*n)
        val mask = ByteArray(n)
        val model = activity.assets.open("pphumanseg.onnx").use { it.readBytes() }
        OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(2)
            env.createSession(model, options).use { session ->
                DataInputStream(file.inputStream().buffered()).use { stream ->
                    File(file.parentFile,"mask.gray").outputStream().buffered().use { output ->
                        for (frame in 0 until count) {
                            stream.readFully(rgb)
                            for (i in 0 until n) for (c in 0..2)
                                input[c*n+i]=(rgb[3*i+c].toInt() and 255)/127.5f-1f
                            OnnxTensor.createTensor(env,FloatBuffer.wrap(input),longArrayOf(1,3,192,192)).use { tensor ->
                                session.run(mapOf("x" to tensor)).use { res ->
                                    val data = (res[0] as OnnxTensor).floatBuffer
                                    for (i in 0 until n) {
                                        val alpha=((data.get(n+i)-0.18f)/0.64f).coerceIn(0f,1f)*255
                                        mask[i]=alpha.toInt().toByte()
                                    }
                                }
                            }
                            output.write(mask)
                            if (frame%12==0) activity.runOnUiThread { channel.invokeMethod("progress", (frame+1.0)/count) }
                        }
                    }
                }
            }
        }
    }
}
