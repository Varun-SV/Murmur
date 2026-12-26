package com.murmur.app

import android.content.Intent
import android.net.Uri
import android.util.Log
import com.google.mediapipe.tasks.genai.llminference.LlmInference
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** Local imports, user-initiated model downloads and the MediaPipe worker. */
class ModelChannel(private val activity: MainActivity, messenger: BinaryMessenger) {
    companion object {
        const val PICK_MODEL = 82
        private val files = mapOf(
            "whisper" to "whisper.bin",
            "indicConformer" to "indicconformer-ml-int8.onnx",
            "hinglish" to "whisper-hi-en.bin",
            "manglish" to "whisper-ml-en.bin",
            "whisperHindi" to "whisper-hi.bin",
            "whisperMalayalam" to "whisper-ml.bin",
            "vad" to "silero_vad.onnx",
            "speaker" to "ecapa_tdnn.onnx", "gemma" to "gemma.task"
        )
    }

    private val context = activity.applicationContext
    private val channel = MethodChannel(messenger, "com.murmur.models")
    private var pending: Pair<String, MethodChannel.Result>? = null
    private var download: ModelDownload? = null
    val downloading: Boolean get() = download != null
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private var gemma: LlmInference? = null
    private var loadedPath: String? = null
    private var idle: ScheduledFuture<*>? = null
    @Volatile private var detached = false

    init {
        // A process killed mid-transfer can leave a large incomplete file.
        worker.execute {
            File(context.filesDir, "models").listFiles()?.forEach {
                if (it.name.endsWith(".partial")) it.delete()
            }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "download" -> downloadModel(call.arguments as? String, result)
                "gemmaTerms" -> {
                    try {
                        activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://ai.google.dev/gemma/terms")))
                        result.success(null)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.error("BROWSER", "View the terms at ai.google.dev/gemma/terms", null)
                    }
                }
                "cancelDownload" -> {
                    download?.cancel()
                    result.success(null)
                }
                "import" -> {
                    val name = files[call.arguments as? String]
                    if (name == null || pending != null || downloading) {
                        result.error("PICK", "Choose one model at a time.", null)
                    } else {
                        pending = name to result
                        try {
                            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                            }, PICK_MODEL)
                        } catch (error: RuntimeException) {
                            pending = null
                            result.error("PICK", "Cannot open the Android file picker.", null)
                        }
                    }
                }
                "refine" -> {
                    val path = call.argument<String>("path")
                    val prompt = call.argument<String>("prompt")
                    if (path == null || prompt == null) {
                        result.error("GEMMA", "Missing model or prompt.", null)
                    } else worker.execute { refine(path, prompt, result) }
                }
                "unload" -> worker.execute {
                    unload()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun downloadModel(id: String?, result: MethodChannel.Result) {
        val asset = ModelDownload.catalog[id]
        val name = files[id]
        if (asset == null || name == null) {
            result.error("MODEL", "This model requires a local file.", null)
            return
        }
        if (pending != null || downloading || MurmurForegroundService.isRunning) {
            result.error("BUSY", "Stop listening and finish any other transfer first.", null)
            return
        }
        val task = ModelDownload(asset)
        download = task
        worker.execute {
            val target = File(context.filesDir, "models/$name")
            var installed = false
            val error = try {
                if (name == files["gemma"]) unload()
                installed = task.download(target) { percent ->
                    activity.runOnUiThread {
                        if (!detached && !task.cancelled) channel.invokeMethod("progress", percent)
                    }
                }
                null
            } catch (_: ModelDownload.InvalidModel) {
                "File verification failed. Please try again."
            } catch (_: ModelDownload.StorageFull) {
                "Free up storage on this phone and try again."
            } catch (_: Exception) {
                "Download failed. Check your connection and free storage, or import a file."
            }
            activity.runOnUiThread {
                download = null
                if (!detached) {
                    when {
                        installed -> result.success(target.absolutePath)
                        task.cancelled -> result.success(null)
                        else -> result.error("DOWNLOAD", error, null)
                    }
                }
            }
        }
    }

    fun onPicked(uri: Uri?) {
        val (name, result) = pending ?: return
        pending = null
        if (uri == null) {
            result.success(null)
            return
        }
        worker.execute {
            val directory = File(context.filesDir, "models")
            val file = File(directory, name)
            val temp = File(directory, "$name.partial")
            try {
                if (name == files["gemma"]) unload()
                check(directory.isDirectory || directory.mkdirs())
                val source = checkNotNull(context.contentResolver.openInputStream(uri))
                // The Malayalam vocabulary is fixed. Check imports against
                // the same pinned checkpoint as an in-app download.
                if (name == files["indicConformer"]) {
                    val installer = ModelDownload(ModelDownload.catalog.getValue("indicConformer"))
                    source.buffered().use { check(installer.install(it, file) {}) }
                    result.success(file.absolutePath)
                    return@execute
                }
                source.buffered().use { input ->
                    if (name in setOf(files["whisper"], files["whisperHindi"], files["whisperMalayalam"],
                            files["hinglish"], files["manglish"])) {
                        input.mark(4)
                        // Little-endian GGML magic used by whisper.cpp.
                        check(input.read() == 0x6c && input.read() == 0x6d &&
                            input.read() == 0x67 && input.read() == 0x67)
                        input.reset()
                    }
                    temp.outputStream().use { output -> check(input.copyTo(output) > 0) }
                }
                check(temp.renameTo(file))
                result.success(file.absolutePath)
            } catch (error: Exception) {
                temp.delete()
                result.error("IMPORT", "Could not import this model. Check its format and free storage.", null)
            }
        }
    }

    // Serialize loading, generation, replacement and release on a dedicated native thread.
    private fun refine(path: String, prompt: String, result: MethodChannel.Result) {
        idle?.cancel(false)
        try {
            if (loadedPath != path) unload()
            val model = gemma ?: LlmInference.createFromOptions(context,
                LlmInference.LlmInferenceOptions.builder()
                    .setModelPath(path).setMaxTokens(1024).build()
            ).also { gemma = it; loadedPath = path }
            result.success(model.generateResponse(prompt))
        } catch (error: Exception) {
            result.error("GEMMA", "Gemma inference failed.", null)
        } catch (error: LinkageError) {
            result.error("GEMMA", "Gemma is unavailable on this device.", null)
        } finally {
            if (!detached && gemma != null) {
                idle = worker.schedule({ unload() }, 60, TimeUnit.SECONDS)
            }
        }
    }

    private fun unload() {
        idle?.cancel(false)
        try {
            gemma?.close()
        } catch (error: RuntimeException) {
            Log.w("Murmur", "Unable to release Gemma", error)
        } finally {
            gemma = null
            loadedPath = null
        }
    }

    fun detach() {
        detached = true
        download?.cancel()
        channel.setMethodCallHandler(null)
        pending = null
        worker.execute { unload() }
        worker.shutdown()
    }
}
