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
        private const val BILINGUAL = "https://github.com/Varun-SV/Murmur/releases/download/v0.6.0/"
        private const val RELEASE = "https://github.com/Varun-SV/Murmur/releases/download/v0.2.0/"
        private const val INDIC = "https://huggingface.co/alexthe4566/indic-whisper-ggml/resolve/" +
            "79fb5eabc61418cb4d33d8fd826750b1285fdccd/"
        val catalog = mapOf(
            "indicConformer" to Asset(
                "https://huggingface.co/csndhanasekar/sherpa-onnx-indicconformer-ml-int8/resolve/" +
                    "394e2c20b57eb0db12839ecff00f904a55ea9f47/model.int8.onnx?download=true",
                137563723, "357382eb9ad4ef45c9269042af953e627ec9ca66a396cad1a2f4ed8562c012a1"
            ),
            "whisper" to Asset(
                "https://huggingface.co/ggerganov/whisper.cpp/resolve/" +
                    "5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base-q5_1.bin?download=true",
                59707625, "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898"
            ),
            "hinglish" to Asset(
                BILINGUAL + "ggml-hinglish-swift-q5_1.bin",
                59707625, "30ba7b988bb0f7b3e3abc4b8aca1a5028cf56060d2142233d240c10f3d5b070a"
            ),
            "manglish" to Asset(
                BILINGUAL + "ggml-manglish-small-q5_1.bin",
                190085487, "ad3a42870fdb15d83bb568f4cd1ac5076ce0d815e9ee492948586f7e09765baf"
            ),
            "whisperHindi" to Asset(
                INDIC + "ggml-hindi-small-q5_1.bin?download=true",
                190085487, "6813fed7ffa6c3fa14490c1f1788d2d8b6e3b7badf59a2f75fb4c5c21cf00f3f"
            ),
            "whisperMalayalam" to Asset(
                INDIC + "ggml-malayalam-medium-q5_0.bin?download=true",
                539212467, "1a1ba89f8354ac0359ddc841c39b5cb51f2e246e02d718aa8c5707e98fe81394"
            ),
            "vad" to Asset(
                RELEASE + "silero_vad.onnx", 2327524,
                "1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3"
            ),
            "speaker" to Asset(
                "https://huggingface.co/Pawls2theWall/equivl-ecapa-voxceleb-onnx/resolve/4393ad2afd9af3621bcf602ac49e380c9de8306b/model_fp16.onnx",
                42324080, "c59760b0a30dd905e3757cbb9ddf5dde22f9a099dc3e74de77c263cbb202e67c"
            ),
            // Public mirror. Keep the original LiteRT Community bundle's size and digest.
            "gemma" to Asset(
                "https://huggingface.co/nikhil2024/gemma3-1b-it-litert-mirror/resolve/" +
                    "bad50bc8328170cf6f30336d33a4efe2d6f03eb4/gemma3-1b-it-int4.task?download=true",
                554661243,
                "e3d981c01aeaaac69a84ffa0d4be13281b3176731063f1bea1c9fe6887bd9dee"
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
        var url = URL(asset.url)
        // Require HTTPS on each hop, including the signed file-host redirect.
        repeat(6) {
            if (cancelled) return false
            if (url.protocol != "https") throw IOException()
            val connection = url.openConnection() as HttpsURLConnection
            try {
                connection.connectTimeout = 15000
                connection.readTimeout = 20000
                connection.useCaches = false
                connection.instanceFollowRedirects = false
                connection.setRequestProperty("Accept-Encoding", "identity")
                when (connection.responseCode) {
                    200 -> return connection.inputStream.use { install(it, destination, progress) }
                    301, 302, 303, 307, 308 ->
                        url = URL(url, connection.getHeaderField("Location") ?: throw IOException())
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
}
