package dev.bilisail.bilisail

import java.io.File
import java.util.concurrent.Executor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StartupLogTest {
    @get:Rule val folder = TemporaryFolder()
    private val direct = Executor { it.run() }

    @Test fun retainsOnlyRecentActivitiesAndRecordsEachMilestoneOnce() {
        val other = folder.newFile("startup-debug.log")
        val core = folder.newFile("core-1-2.log")
        for (n in 1..7) folder.newFile("startup-100000000000000$n-2.log")
        val log = StartupLog({ folder.root }, 42, true, direct)
        log.record(StartupLog.Event.activityCreated)
        repeat(100) { log.record(StartupLog.Event.flutterUiDisplayed) }
        log.record(StartupLog.Event.windowDraw)
        val files = checkNotNull(folder.root.listFiles())
        assertEquals(7, files.size)
        assertTrue(core.exists() && other.exists())
        val lines = files.single { it.name.endsWith("-42.log") }.readLines()
        assertEquals(3, lines.size)
        assertTrue(lines.all { it.contains("\"cachedEngine\":true") })
        assertTrue(lines.first().contains("activityCreated"))
        assertTrue(lines.last().contains("windowDraw"))
    }

    @Test fun unavailableStorageDoesNotInterruptStartup() {
        val file = folder.newFile("blocked")
        val log = StartupLog({ File(file, "logs") }, 1, false, direct)
        log.record(StartupLog.Event.activityCreated)
        log.record(StartupLog.Event.engineAttached)
        assertEquals(0L, file.length())
    }
}
