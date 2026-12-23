package com.murmur.app

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

/** Only identifiers cross the Flutter channel. Each asset is pinned to its release and bytes. */
internal class ModelDownload(private val asset: Asset) {
    data class Asset(val filename: String, val bytes: Long, val sha256: String)

    companion object {
        private const val RELEASE = "https://github.com/Varun-SV/Murmur/releases/download/v0.2.0/"
        val catalog = mapOf(
            "whisper" to Asset(
                "ggml-base.bin", 147951465,
                "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
            ),
            "vad" to Asset(
                "silero_vad.onnx", 2327524,
                "1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3"
            )
        )
    }

    @Volatile var cancelled = false
        private set

    fun cancel() {
        cancelled = true
    }

    fun download(destination: File, progress: (Int) -> Unit): Boolean {
        val directory = checkNotNull(destination.parentFile)
        check(directory.isDirectory || directory.mkdirs())
        if (directory.usableSpace < asset.bytes) throw StorageFull()
        if (cancelled) return false
        val connection = URL(RELEASE + asset.filename).openConnection() as HttpsURLConnection
        try {
            connection.connectTimeout = 15000
            connection.readTimeout = 20000
            connection.useCaches = false
            connection.setRequestProperty("Accept-Encoding", "identity")
            if (connection.responseCode != 200) {
                throw IOException("Download unavailable. Try again or import a local file.")
            }
            return connection.inputStream.use { install(it, destination, progress) }
        } finally {
            connection.disconnect()
        }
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
}
