package com.jenovatech.klippod.render

import android.content.Context
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.atomic.AtomicBoolean

/**
 * CapCut-style native render path:
 * MediaCodec decode → GLES compose (scale/letterbox) → MediaCodec encode → mux audio.
 *
 * Used when Dart decides the job does not need FFmpeg/libass filter parity
 * (no ASS burn / AF / complex gamer graphs). Complex jobs stay on FFmpeg
 * with h264_mediacodec so ASS/layout look identical to VideoPipelineOld.
 */
class CapCutRenderEngine(private val context: Context) {
    data class Request(
        val inputPath: String,
        val outputPath: String,
        val startMs: Long,
        val endMs: Long,
        val outWidth: Int,
        val outHeight: Int,
        val bitRate: Int,
        val frameRate: Int = 30,
        val fitMode: String = "contain", // contain | cover
    )

    fun render(req: Request, onProgress: (Double) -> Unit): Map<String, Any?> {
        val input = File(req.inputPath)
        require(input.exists()) { "Input missing: ${req.inputPath}" }
        require(req.endMs > req.startMs) { "Invalid trim range" }
        require(req.outWidth > 0 && req.outHeight > 0) { "Invalid output size" }

        val outFile = File(req.outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val extractor = MediaExtractor()
        extractor.setDataSource(req.inputPath)
        val videoTrack = selectTrack(extractor, "video/")
            ?: throw IllegalStateException("No video track")
        extractor.selectTrack(videoTrack)
        val videoFormat = extractor.getTrackFormat(videoTrack)
        val mime = videoFormat.getString(MediaFormat.KEY_MIME)
            ?: throw IllegalStateException("Missing video mime")

        val srcW = videoFormat.getInteger(MediaFormat.KEY_WIDTH)
        val srcH = videoFormat.getInteger(MediaFormat.KEY_HEIGHT)
        val durationUs = ((req.endMs - req.startMs) * 1000L).coerceAtLeast(1_000L)
        val startUs = req.startMs * 1000L
        val endUs = req.endMs * 1000L

        extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

        val encoderFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, req.outWidth, req.outHeight).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, req.bitRate.coerceAtLeast(1_000_000))
            setInteger(MediaFormat.KEY_FRAME_RATE, req.frameRate.coerceIn(15, 60))
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 0)
        }

        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        encoder.configure(encoderFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val inputSurface = encoder.createInputSurface()
        encoder.start()

        val gl = GlComposer(inputSurface, req.outWidth, req.outHeight, srcW, srcH, req.fitMode)
        gl.setup()

        val decoder = MediaCodec.createDecoderByType(mime)
        val outputSurface = gl.surfaceTexture
        val decodeSurface = Surface(outputSurface)
        decoder.configure(videoFormat, decodeSurface, null, 0)
        decoder.start()

        val muxer = MediaMuxer(req.outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var muxerStarted = false
        var videoMuxTrack = -1
        var audioMuxTrack = -1

        val audioExtractor = MediaExtractor()
        audioExtractor.setDataSource(req.inputPath)
        val audioTrackIndex = selectTrack(audioExtractor, "audio/")
        var audioFormat: MediaFormat? = null
        if (audioTrackIndex != null) {
            audioExtractor.selectTrack(audioTrackIndex)
            audioFormat = audioExtractor.getTrackFormat(audioTrackIndex)
            audioExtractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        }

        val info = MediaCodec.BufferInfo()
        val encInfo = MediaCodec.BufferInfo()
        var inputDone = false
        var outputDone = false
        var encodedFrames = 0
        val frameTimeoutUs = 10_000L
        var lastPts = -1L

        try {
            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = decoder.dequeueInputBuffer(frameTimeoutUs)
                    if (inIndex >= 0) {
                        val buffer = decoder.getInputBuffer(inIndex)!!
                        val sampleSize = extractor.readSampleData(buffer, 0)
                        val sampleTime = extractor.sampleTime
                        if (sampleSize < 0 || sampleTime > endUs) {
                            decoder.queueInputBuffer(
                                inIndex, 0, 0, 0L,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            val flags = extractor.sampleFlags
                            decoder.queueInputBuffer(inIndex, 0, sampleSize, sampleTime, flags)
                            extractor.advance()
                        }
                    }
                }

                var decoderOutputAvailable = true
                while (decoderOutputAvailable) {
                    val outIndex = decoder.dequeueOutputBuffer(info, frameTimeoutUs)
                    when {
                        outIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> decoderOutputAvailable = false
                        outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> Unit
                        outIndex >= 0 -> {
                            val doRender = info.size > 0 && info.presentationTimeUs >= startUs
                            val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                            decoder.releaseOutputBuffer(outIndex, doRender)
                            if (doRender) {
                                val ptsNs = (info.presentationTimeUs - startUs).coerceAtLeast(0L) * 1000L
                                gl.awaitFrame()
                                gl.drawFrame(ptsNs)
                                drainEncoder(
                                    encoder, encInfo, muxer,
                                    onTrack = { fmt ->
                                        videoMuxTrack = muxer.addTrack(fmt)
                                        if (audioFormat != null && audioMuxTrack < 0) {
                                            audioMuxTrack = muxer.addTrack(audioFormat!!)
                                        }
                                        muxer.start()
                                        muxerStarted = true
                                    },
                                    videoTrack = { videoMuxTrack },
                                    muxerStarted = { muxerStarted },
                                    onEncoded = {
                                        encodedFrames++
                                        val p = (info.presentationTimeUs - startUs).toDouble() / durationUs.toDouble()
                                        onProgress(p.coerceIn(0.0, 0.95))
                                    },
                                )
                                lastPts = info.presentationTimeUs
                            }
                            if (eos) {
                                encoder.signalEndOfInputStream()
                                decoderOutputAvailable = false
                            }
                            if (info.presentationTimeUs > endUs) {
                                encoder.signalEndOfInputStream()
                                inputDone = true
                                decoderOutputAvailable = false
                            }
                        }
                    }
                }

                // Finish draining encoder after EOS signal.
                val finished = drainEncoder(
                    encoder, encInfo, muxer,
                    onTrack = { fmt ->
                        if (!muxerStarted) {
                            videoMuxTrack = muxer.addTrack(fmt)
                            if (audioFormat != null && audioMuxTrack < 0) {
                                audioMuxTrack = muxer.addTrack(audioFormat!!)
                            }
                            muxer.start()
                            muxerStarted = true
                        }
                    },
                    videoTrack = { videoMuxTrack },
                    muxerStarted = { muxerStarted },
                    onEncoded = { encodedFrames++ },
                    untilEos = false,
                )
                if (finished) outputDone = true
            }

            // Final encoder drain to EOS.
            while (true) {
                val done = drainEncoder(
                    encoder, encInfo, muxer,
                    onTrack = {},
                    videoTrack = { videoMuxTrack },
                    muxerStarted = { muxerStarted },
                    onEncoded = {},
                    untilEos = true,
                )
                if (done) break
            }

            if (muxerStarted && audioTrackIndex != null && audioMuxTrack >= 0) {
                copyAudio(audioExtractor, muxer, audioMuxTrack, startUs, endUs)
            }

            onProgress(1.0)
            return mapOf(
                "ok" to true,
                "path" to req.outputPath,
                "engine" to "capcut_native_mediacodec",
                "frames" to encodedFrames,
                "lastPtsUs" to lastPts,
                "size" to outFile.length(),
            )
        } finally {
            try { decoder.stop() } catch (_: Throwable) {}
            try { decoder.release() } catch (_: Throwable) {}
            try { encoder.stop() } catch (_: Throwable) {}
            try { encoder.release() } catch (_: Throwable) {}
            try { decodeSurface.release() } catch (_: Throwable) {}
            try { gl.release() } catch (_: Throwable) {}
            try { extractor.release() } catch (_: Throwable) {}
            try { audioExtractor.release() } catch (_: Throwable) {}
            try {
                if (muxerStarted) muxer.stop()
            } catch (_: Throwable) {}
            try { muxer.release() } catch (_: Throwable) {}
        }
    }

    private fun drainEncoder(
        encoder: MediaCodec,
        info: MediaCodec.BufferInfo,
        muxer: MediaMuxer,
        onTrack: (MediaFormat) -> Unit,
        videoTrack: () -> Int,
        muxerStarted: () -> Boolean,
        onEncoded: () -> Unit,
        untilEos: Boolean = false,
    ): Boolean {
        while (true) {
            val outIndex = encoder.dequeueOutputBuffer(info, if (untilEos) 10_000L else 0L)
            when {
                outIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> return false
                outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (!muxerStarted()) onTrack(encoder.outputFormat)
                }
                outIndex >= 0 -> {
                    val encoded = encoder.getOutputBuffer(outIndex)
                        ?: throw IllegalStateException("Null encoder buffer")
                    if (info.size > 0 && muxerStarted() && videoTrack() >= 0) {
                        if ((info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                            encoded.position(info.offset)
                            encoded.limit(info.offset + info.size)
                            muxer.writeSampleData(videoTrack(), encoded, info)
                            onEncoded()
                        }
                    }
                    val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    encoder.releaseOutputBuffer(outIndex, false)
                    if (eos) return true
                }
            }
        }
    }

    private fun copyAudio(
        extractor: MediaExtractor,
        muxer: MediaMuxer,
        track: Int,
        startUs: Long,
        endUs: Long,
    ) {
        val buffer = ByteBuffer.allocate(256 * 1024)
        val info = MediaCodec.BufferInfo()
        while (true) {
            val sampleSize = extractor.readSampleData(buffer, 0)
            if (sampleSize < 0) break
            val time = extractor.sampleTime
            if (time > endUs) break
            if (time >= startUs) {
                info.offset = 0
                info.size = sampleSize
                info.presentationTimeUs = time - startUs
                info.flags = extractor.sampleFlags
                buffer.position(0)
                buffer.limit(sampleSize)
                muxer.writeSampleData(track, buffer, info)
            }
            extractor.advance()
        }
    }

    private fun selectTrack(extractor: MediaExtractor, prefix: String): Int? {
        for (i in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith(prefix)) return i
        }
        return null
    }

    private class GlComposer(
        private val encoderSurface: Surface,
        private val outW: Int,
        private val outH: Int,
        private val srcW: Int,
        private val srcH: Int,
        private val fitMode: String,
    ) {
        lateinit var surfaceTexture: SurfaceTexture
            private set

        private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
        private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
        private var eglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
        private var texId = 0
        private var program = 0
        private var aPos = 0
        private var aTex = 0
        private var uMtx = 0
        private val stMatrix = FloatArray(16)
        private val frameAvailable = AtomicBoolean(false)
        private val latchLock = Object()
        private var vertexBuf: FloatBuffer? = null
        private var texBuf: FloatBuffer? = null
        private var handlerThread: HandlerThread? = null

        fun setup() {
            eglSetup()
            texId = createOesTexture()
            surfaceTexture = SurfaceTexture(texId)
            surfaceTexture.setDefaultBufferSize(srcW, srcH)
            handlerThread = HandlerThread("capcut-gl").also { it.start() }
            val handler = Handler(handlerThread!!.looper)
            surfaceTexture.setOnFrameAvailableListener({
                frameAvailable.set(true)
                synchronized(latchLock) { latchLock.notifyAll() }
            }, handler)
            program = buildProgram(VERT, FRAG)
            aPos = GLES20.glGetAttribLocation(program, "aPosition")
            aTex = GLES20.glGetAttribLocation(program, "aTexCoord")
            uMtx = GLES20.glGetUniformLocation(program, "uSTMatrix")
            buildGeometry()
        }

        fun awaitFrame(timeoutMs: Long = 2500) {
            val start = System.currentTimeMillis()
            synchronized(latchLock) {
                while (!frameAvailable.get()) {
                    val left = timeoutMs - (System.currentTimeMillis() - start)
                    if (left <= 0) throw IllegalStateException("GL frame timeout")
                    latchLock.wait(left)
                }
            }
        }

        fun drawFrame(ptsNs: Long) {
            frameAvailable.set(false)
            surfaceTexture.updateTexImage()
            surfaceTexture.getTransformMatrix(stMatrix)
            GLES20.glViewport(0, 0, outW, outH)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glUseProgram(program)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texId)
            val uTex = GLES20.glGetUniformLocation(program, "sTexture")
            if (uTex >= 0) GLES20.glUniform1i(uTex, 0)
            vertexBuf!!.position(0)
            GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 0, vertexBuf)
            GLES20.glEnableVertexAttribArray(aPos)
            texBuf!!.position(0)
            GLES20.glVertexAttribPointer(aTex, 2, GLES20.GL_FLOAT, false, 0, texBuf)
            GLES20.glEnableVertexAttribArray(aTex)
            GLES20.glUniformMatrix4fv(uMtx, 1, false, stMatrix, 0)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            EGLExt.eglPresentationTimeANDROID(eglDisplay, eglSurface, ptsNs)
            if (!EGL14.eglSwapBuffers(eglDisplay, eglSurface)) {
                throw IllegalStateException("eglSwapBuffers failed")
            }
        }

        fun release() {
            try { surfaceTexture.release() } catch (_: Throwable) {}
            if (program != 0) GLES20.glDeleteProgram(program)
            if (texId != 0) {
                val t = intArrayOf(texId)
                GLES20.glDeleteTextures(1, t, 0)
            }
            if (eglDisplay !== EGL14.EGL_NO_DISPLAY) {
                EGL14.eglMakeCurrent(
                    eglDisplay,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_CONTEXT,
                )
                if (eglSurface !== EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(eglDisplay, eglSurface)
                if (eglContext !== EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(eglDisplay, eglContext)
                EGL14.eglTerminate(eglDisplay)
            }
            eglDisplay = EGL14.EGL_NO_DISPLAY
            eglContext = EGL14.EGL_NO_CONTEXT
            eglSurface = EGL14.EGL_NO_SURFACE
            try { handlerThread?.quitSafely() } catch (_: Throwable) {}
        }

        private fun buildGeometry() {
            val srcAspect = srcW.toFloat() / srcH.toFloat()
            val dstAspect = outW.toFloat() / outH.toFloat()
            var scaleX = 1f
            var scaleY = 1f
            if (fitMode == "cover") {
                if (srcAspect > dstAspect) scaleX = srcAspect / dstAspect
                else scaleY = dstAspect / srcAspect
            } else {
                // contain / letterbox (matches FFmpeg pad+scale decrease default feel)
                if (srcAspect > dstAspect) scaleY = dstAspect / srcAspect
                else scaleX = srcAspect / dstAspect
            }
            val verts = floatArrayOf(
                -scaleX, -scaleY,
                scaleX, -scaleY,
                -scaleX, scaleY,
                scaleX, scaleY,
            )
            val tex = floatArrayOf(
                0f, 0f,
                1f, 0f,
                0f, 1f,
                1f, 1f,
            )
            vertexBuf = ByteBuffer.allocateDirect(verts.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(verts)
            vertexBuf!!.position(0)
            texBuf = ByteBuffer.allocateDirect(tex.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(tex)
            texBuf!!.position(0)
        }

        private fun eglSetup() {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val version = IntArray(2)
            EGL14.eglInitialize(eglDisplay, version, 0, version, 1)
            val attribList = intArrayOf(
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                EGLExt.EGL_RECORDABLE_ANDROID, 1,
                EGL14.EGL_NONE,
            )
            val configs = arrayOfNulls<EGLConfig>(1)
            val num = IntArray(1)
            EGL14.eglChooseConfig(eglDisplay, attribList, 0, configs, 0, 1, num, 0)
            val ctxAttrib = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE)
            eglContext = EGL14.eglCreateContext(eglDisplay, configs[0], EGL14.EGL_NO_CONTEXT, ctxAttrib, 0)
            val surfaceAttrib = intArrayOf(EGL14.EGL_NONE)
            eglSurface = EGL14.eglCreateWindowSurface(eglDisplay, configs[0], encoderSurface, surfaceAttrib, 0)
            EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
        }

        private fun createOesTexture(): Int {
            val tex = IntArray(1)
            GLES20.glGenTextures(1, tex, 0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, tex[0])
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            return tex[0]
        }

        private fun buildProgram(vert: String, frag: String): Int {
            val v = loadShader(GLES20.GL_VERTEX_SHADER, vert)
            val f = loadShader(GLES20.GL_FRAGMENT_SHADER, frag)
            val p = GLES20.glCreateProgram()
            GLES20.glAttachShader(p, v)
            GLES20.glAttachShader(p, f)
            GLES20.glLinkProgram(p)
            val link = IntArray(1)
            GLES20.glGetProgramiv(p, GLES20.GL_LINK_STATUS, link, 0)
            if (link[0] == 0) throw IllegalStateException("GL link fail: ${GLES20.glGetProgramInfoLog(p)}")
            return p
        }

        private fun loadShader(type: Int, code: String): Int {
            val s = GLES20.glCreateShader(type)
            GLES20.glShaderSource(s, code)
            GLES20.glCompileShader(s)
            val compiled = IntArray(1)
            GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, compiled, 0)
            if (compiled[0] == 0) throw IllegalStateException("GL compile fail: ${GLES20.glGetShaderInfoLog(s)}")
            return s
        }

        companion object {
            private const val VERT = """
                attribute vec4 aPosition;
                attribute vec4 aTexCoord;
                uniform mat4 uSTMatrix;
                varying vec2 vTexCoord;
                void main() {
                  gl_Position = aPosition;
                  vTexCoord = (uSTMatrix * aTexCoord).xy;
                }
            """
            private const val FRAG = """
                #extension GL_OES_EGL_image_external : require
                precision mediump float;
                varying vec2 vTexCoord;
                uniform samplerExternalOES sTexture;
                void main() {
                  gl_FragColor = texture2D(sTexture, vTexCoord);
                }
            """
        }
    }

    companion object {
        private const val TAG = "CapCutRenderEngine"
    }
}
