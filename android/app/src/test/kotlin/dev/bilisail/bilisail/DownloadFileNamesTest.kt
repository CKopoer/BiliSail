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

    @Test fun eachFolderKeepsTheOriginalMediaNames() {
        val title = "标题 🎬"
        for ((index, format) in listOf("mp4", "mkv").withIndex()) {
            val counter = reserveDownloadFolder(folder.root, title, emptySet())
            assertEquals(index + 1, counter)
            val parent = File(folder.root, downloadFolderName(title, counter))
            assertTrue(parent.isDirectory)
            val media = File(parent, downloadFileName(title, "media.$format"))
            assertEquals("标题 🎬.$format", media.name)
            assertTrue(media.createNewFile())
        }
        assertTrue(File(folder.root, "标题 🎬/标题 🎬.mp4").isFile)
        assertTrue(File(folder.root, "标题 🎬 (2)/标题 🎬.mkv").isFile)
    }

    @Test fun skipsUserFilesAndFoldersAndMissingFoldersOwnedByOtherTasks() {
        folder.newFolder("标题")
        folder.newFile("标题 (2)").writeText("keep")
        val counter = reserveDownloadFolder(folder.root, "标题", setOf("标题 (3)"))
        assertEquals(4, counter)
        assertTrue(File(folder.root, "标题 (4)").isDirectory)
        assertEquals("keep", File(folder.root, "标题 (2)").readText())
    }

    @Test fun concurrentReservationsKeepEachPairTogether() {
        val executor = Executors.newFixedThreadPool(3)
        try {
            val results = List(6) {
                executor.submit<Int> { reserveDownloadFolder(folder.root, "test", emptySet()) }
            }.map { it.get() }
            assertEquals((1..6).toSet(), results.toSet())
            for (index in results) {
                val dir = File(folder.root, downloadFolderName("test", index))
                for (key in listOf("video.m4s", "audio.m4s")) {
                    val file = File(dir, downloadFileName("test", key))
                    assertEquals("test.$key", file.name)
                    assertTrue(file.createNewFile())
                }
            }
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun rejectsPathsAndUnsupportedKeys() {
        for (name in listOf("", "../outside", "a/b", "a\\b", ".hidden", "a\u0000b", "长".repeat(90))) {
            assertThrows(IllegalArgumentException::class.java) { downloadFileName(name, "media.mp4") }
            assertThrows(IllegalArgumentException::class.java) { reserveDownloadFolder(folder.root, name, emptySet()) }
        }
        assertThrows(IllegalArgumentException::class.java) { downloadFileName("标题", "other.mp4") }
    }
}
