package dev.bilisail.bilisail

import java.io.File
import java.util.concurrent.Executors
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DownloadFileNamesTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun mergedFilesUseTitlesAndKeepExistingFiles() {
        for (format in listOf("mp4", "mkv")) {
            val keys = setOf("media.$format")
            val stem = reserveDownloadStem(folder.root, "标题 🎬", keys, emptySet())
            val original = File(folder.root, "标题 🎬.$format")
            assertTrue(original.isFile)
            original.writeText("keep")
            assertEquals("标题 🎬 (2)", reserveDownloadStem(folder.root, stem, keys, emptySet()))
            assertEquals("keep", original.readText())
        }
    }

    @Test fun tracksShareOneCounterAndDoNotReuseMissingFilesOwnedByOtherTasks() {
        val keys = setOf("video.m4s", "audio.m4s")
        folder.newFile("标题.audio.m4s")
        val chosen = reserveDownloadStem(folder.root, "标题", keys, setOf("标题 (2).video.m4s"))
        assertEquals("标题 (3)", chosen)
        assertEquals(setOf("标题.audio.m4s", "标题 (3).video.m4s", "标题 (3).audio.m4s"),
            folder.root.list()!!.toSet())
    }

    @Test fun concurrentReservationsKeepEachPairTogether() {
        val executor = Executors.newFixedThreadPool(3)
        try {
            val results = List(6) {
                executor.submit<String> {
                    reserveDownloadStem(folder.root, "test", setOf("video.m4s", "audio.m4s"), emptySet())
                }
            }.map { it.get() }
            assertEquals(6, results.distinct().size)
            for (stem in results) {
                assertTrue(File(folder.root, "$stem.video.m4s").isFile)
                assertTrue(File(folder.root, "$stem.audio.m4s").isFile)
            }
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun rejectsPathsAndUnsupportedKeys() {
        for (name in listOf("", "../outside", "a/b", "a\\b", ".hidden", "a\u0000b", "长".repeat(90))) {
            assertThrows(IllegalArgumentException::class.java) { downloadFileName(name, "media.mp4") }
        }
        assertThrows(IllegalArgumentException::class.java) { downloadFileName("标题", "other.mp4") }
    }
}
