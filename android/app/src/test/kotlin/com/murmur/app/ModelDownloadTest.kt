package com.murmur.app

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ModelDownloadTest {
    @get:Rule val directory = TemporaryFolder()
    private val sample = ModelDownload.Asset(
        "sample.bin", 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    )

    @Test fun verifiedDownloadReplacesOldFile() {
        val target = directory.newFile("model")
        target.writeText("old")
        val progress = mutableListOf<Int>()
        assertTrue(ModelDownload(sample).install("abc".byteInputStream(), target) { progress.add(it) })
        assertEquals("abc", target.readText())
        assertEquals(100, progress.last())
        assertEquals(1, directory.root.listFiles()!!.size)
    }

    @Test fun gemmaUsesPinnedPublicMirrorWithOriginalBundleDigest() {
        val catalog = ModelDownload.catalog
        assertEquals(setOf("whisper", "whisperHindi", "whisperMalayalam", "hinglish", "manglish", "vad", "speaker", "gemma", "indicConformer"), catalog.keys)
        for (asset in catalog.values) {
            assertTrue(asset.url.startsWith("https://"))
            assertTrue(asset.sha256.matches(Regex("[0-9a-f]{64}")))
        }
        val gemma = catalog.getValue("gemma")
        assertEquals(
            "https://huggingface.co/nikhil2024/gemma3-1b-it-litert-mirror/resolve/" +
                "bad50bc8328170cf6f30336d33a4efe2d6f03eb4/gemma3-1b-it-int4.task?download=true",
            gemma.url
        )
        assertEquals(554661243L, gemma.bytes)
        assertEquals("e3d981c01aeaaac69a84ffa0d4be13281b3176731063f1bea1c9fe6887bd9dee", gemma.sha256)
    }

    @Test fun bilingualPacksAreDistinctAndPinnedToTheRelease() {
        val root = "https://github.com/Varun-SV/Murmur/releases/download/v0.6.0/"
        val hi = ModelDownload.catalog.getValue("hinglish")
        val ml = ModelDownload.catalog.getValue("manglish")
        assertEquals(root + "ggml-hinglish-swift-q5_1.bin", hi.url)
        assertEquals(59707625L, hi.bytes)
        assertEquals("30ba7b988bb0f7b3e3abc4b8aca1a5028cf56060d2142233d240c10f3d5b070a", hi.sha256)
        assertEquals(root + "ggml-manglish-small-q5_1.bin", ml.url)
        assertEquals(190085487L, ml.bytes)
        assertEquals("ad3a42870fdb15d83bb568f4cd1ac5076ce0d815e9ee492948586f7e09765baf", ml.sha256)
    }

    @Test fun indicConformerMatchesBundledMalayalamVocabulary() {
        val asset = ModelDownload.catalog.getValue("indicConformer")
        assertTrue(asset.url.endsWith("394e2c20b57eb0db12839ecff00f904a55ea9f47/model.int8.onnx?download=true"))
        assertEquals(137563723L, asset.bytes)
        assertEquals("357382eb9ad4ef45c9269042af953e627ec9ca66a396cad1a2f4ed8562c012a1", asset.sha256)
    }

    @Test fun languageModelsArePinnedAndSeparateFromBase() {
        val base = ModelDownload.catalog.getValue("whisper")
        assertEquals(59707625L, base.bytes)
        assertEquals("422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898", base.sha256)
        assertTrue(base.url.endsWith("5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base-q5_1.bin?download=true"))
        val prefix = "https://huggingface.co/alexthe4566/indic-whisper-ggml/resolve/" +
            "79fb5eabc61418cb4d33d8fd826750b1285fdccd/"
        val hindi = ModelDownload.catalog.getValue("whisperHindi")
        assertEquals(prefix + "ggml-hindi-small-q5_1.bin?download=true", hindi.url)
        assertEquals(190085487L, hindi.bytes)
        assertEquals("6813fed7ffa6c3fa14490c1f1788d2d8b6e3b7badf59a2f75fb4c5c21cf00f3f", hindi.sha256)
        val malayalam = ModelDownload.catalog.getValue("whisperMalayalam")
        assertEquals(prefix + "ggml-malayalam-medium-q5_0.bin?download=true", malayalam.url)
        assertEquals(539212467L, malayalam.bytes)
        assertEquals("1a1ba89f8354ac0359ddc841c39b5cb51f2e246e02d718aa8c5707e98fe81394", malayalam.sha256)
    }

    @Test fun wrongHashTruncationAndExcessPreserveExistingFile() {
        val target = directory.newFile("model")
        target.writeText("old")
        for (invalid in listOf("abd", "ab", "abcd", "")) {
            assertThrows(ModelDownload.InvalidModel::class.java) {
                ModelDownload(sample).install(invalid.byteInputStream(), target) {}
            }
            assertEquals("old", target.readText())
            assertEquals(1, directory.root.listFiles()!!.size)
        }
    }

    @Test fun cancellationBeforeCommitPreservesExistingFile() {
        val target = directory.newFile("model")
        target.writeText("old")
        val task = ModelDownload(sample)
        assertFalse(task.install("abc".byteInputStream(), target) { task.cancel() })
        assertEquals("old", target.readText())
        assertEquals(1, directory.root.listFiles()!!.size)
    }
}
