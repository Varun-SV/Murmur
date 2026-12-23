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

    @Test fun credentialsAreRestrictedToTheExactGemmaAsset() {
        val catalog = ModelDownload.catalog
        assertEquals(setOf("whisper", "vad", "speaker", "gemma"), catalog.keys)
        for ((id, asset) in catalog) {
            assertTrue(asset.url.startsWith("https://"))
            assertTrue(asset.sha256.matches(Regex("[0-9a-f]{64}")))
            assertNull(ModelDownload.authorization(asset.url, null))
            val header = ModelDownload.authorization(asset.url, "read")
            if (id == "gemma") assertEquals("Bearer read", header) else assertNull(header)
        }
        assertNull(ModelDownload.authorization("https://example.com/weights", "read"))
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
