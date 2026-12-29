package dev.bilisail.bilisail

import java.io.File
import java.io.IOException
import java.util.EnumSet
import java.util.concurrent.Executor
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Activity evidence survives a restart even when Dart never opens the core log. */
internal class StartupLog(
    private val directory: () -> File,
    private val pid: Int,
    private val cachedEngine: Boolean,
    private val writer: Executor = worker,
) {
    enum class Event {
        activityCreated, engineAttached, activityResumed, flutterUiDisplayed,
        windowDraw, windowFocused, activityDestroyed,
    }

    private val started = System.currentTimeMillis()
    private val name = "startup-${started * 1000}-$pid.log"
    private val recorded = EnumSet.noneOf(Event::class.java)

    // Called only on the platform thread, once per milestone per Activity.
    fun record(event: Event) {
        if (!recorded.add(event)) return
        val now = System.currentTimeMillis()
        writer.execute {
            try {
                val root = directory()
                if (!root.isDirectory && !root.mkdirs()) return@execute
                val file = File(root, name)
                if (event != Event.activityCreated && !file.exists()) return@execute
                file.appendText(
                    """{"timeMs":$now,"event":"${event.name}","cachedEngine":$cachedEngine}""" + "\n"
                )
                if (event == Event.activityCreated) {
                    root.listFiles()?.filter { pattern.matches(it.name) && it.isFile }
                        ?.sortedByDescending { it.name }?.drop(5)?.forEach { it.delete() }
                }
            } catch (_: IOException) {
                // Storage failures must not interrupt startup.
            } catch (_: SecurityException) {
                // The app's private storage may be unavailable.
            }
        }
    }

    companion object {
        private val pattern = Regex("""startup-\d+-\d+\.log""")
        // Serialize Activity replacements, releasing the thread after startup.
        private val worker = ThreadPoolExecutor(
            0, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue()
        )

        fun afterWrites(callback: () -> Unit) = worker.execute(callback)
    }
}
