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
        assertEquals(setOf("whisper", "vad", "speaker", "gemma"), catalog.keys)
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
