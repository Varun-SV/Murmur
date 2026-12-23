package com.murmur.app

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

/** Only identifiers cross the Flutter channel. Each asset is pinned to its release and bytes. */
internal class ModelDownload(private val asset: Asset) {
    data class Asset(val url: String, val bytes: Long, val sha256: String)

    companion object {
        private const val RELEASE = "https://github.com/Varun-SV/Murmur/releases/download/v0.2.0/"
        const val GEMMA_PAGE = "https://huggingface.co/litert-community/Gemma3-1B-IT"
        private const val GEMMA_URL = "$GEMMA_PAGE/resolve/a9bd85643f05cdb1e5cd5af7ba4e74b0e8210ca0/gemma3-1b-it-int4.task"
        val catalog = mapOf(
            "whisper" to Asset(
                RELEASE + "ggml-base.bin", 147951465,
                "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
            ),
            "vad" to Asset(
                RELEASE + "silero_vad.onnx", 2327524,
                "1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3"
            ),
            "speaker" to Asset(
                "https://huggingface.co/Pawls2theWall/equivl-ecapa-voxceleb-onnx/resolve/4393ad2afd9af3621bcf602ac49e380c9de8306b/model_fp16.onnx",
                42324080, "c59760b0a30dd905e3757cbb9ddf5dde22f9a099dc3e74de77c263cbb202e67c"
            ),
            "gemma" to Asset(
                GEMMA_URL, 554661243,
                "e3d981c01aeaaac69a84ffa0d4be13281b3176731063f1bea1c9fe6887bd9dee"
            )
        )

        fun authorization(url: String, token: String?): String? =
            if (url == GEMMA_URL && token != null) "Bearer $token" else null
    }

    @Volatile var cancelled = false
        private set

    fun cancel() {
        cancelled = true
    }

    fun download(destination: File, token: String?, progress: (Int) -> Unit): Boolean {
        val directory = checkNotNull(destination.parentFile)
        check(directory.isDirectory || directory.mkdirs())
        if (directory.usableSpace < asset.bytes) throw StorageFull()
        var url = URL(asset.url)
        // Handle redirects ourselves. Never forward the one-use credential to a file host.
        repeat(6) { hop ->
            if (cancelled) return false
            if (url.protocol != "https") throw IOException()
            val connection = url.openConnection() as HttpsURLConnection
            try {
                connection.connectTimeout = 15000
                connection.readTimeout = 20000
                connection.useCaches = false
                connection.instanceFollowRedirects = false
                connection.setRequestProperty("Accept-Encoding", "identity")
                if (hop == 0) authorization(url.toString(), token)?.let {
                    connection.setRequestProperty("Authorization", it)
                }
                when (connection.responseCode) {
                    200 -> return connection.inputStream.use { install(it, destination, progress) }
                    301, 302, 303, 307, 308 ->
                        url = URL(url, connection.getHeaderField("Location") ?: throw IOException())
                    401, 403 -> if (asset.url == GEMMA_URL) throw AccessDenied() else throw IOException()
                    else -> throw IOException()
                }
            } finally {
                connection.disconnect()
            }
        }
        throw IOException()
    }

    // The live model remains untouched until a complete file passes both checks.
    fun install(source: InputStream, destination: File, progress: (Int) -> Unit): Boolean {
        val temp = File.createTempFile("model-", ".partial", destination.parentFile)
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(64 * 1024)
            var copied = 0L
            var previous = -1
            temp.outputStream().buffered().use { output ->
                while (!cancelled) {
                    val count = source.read(buffer)
                    if (count < 0) break
                    copied += count
                    if (copied > asset.bytes) throw InvalidModel()
                    output.write(buffer, 0, count)
                    digest.update(buffer, 0, count)
                    val percent = (copied * 100 / asset.bytes).toInt()
                    if (percent != previous) {
                        progress(percent)
                        previous = percent
                    }
                }
            }
            if (cancelled) return false
            val hash = digest.digest().joinToString("") { "%02x".format(it) }
            if (copied != asset.bytes || hash != asset.sha256) throw InvalidModel()
            if (cancelled) return false
            check(temp.renameTo(destination))
            return true
        } finally {
            temp.delete()
        }
    }

    class InvalidModel : IOException()
    class StorageFull : IOException()
    class AccessDenied : IOException()
}
