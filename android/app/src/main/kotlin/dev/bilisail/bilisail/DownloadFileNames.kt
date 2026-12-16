package dev.bilisail.bilisail

import java.io.File
import java.io.IOException

/** Keep the journal's media keys independent of the names visible in shared storage. */
internal fun downloadFileName(stem: String, key: String): String {
    require(stem.isNotBlank() && !stem.startsWith('.') &&
        stem.none { it.isISOControl() || it in "<>:\"/\\|?*" })
    val suffix = when (key) {
        "video.m4s", "audio.m4s" -> key
        "media.mp4", "media.mkv" -> key.substringAfter('.')
        else -> throw IllegalArgumentException()
    }
    val name = "$stem.$suffix"
    require(name.toByteArray().size <= 255)
    return name
}

/** Reserve both tracks with the same counter, even across concurrent downloads. */
internal fun reserveDownloadStem(
    folder: File,
    stem: String,
    keys: Set<String>,
    reserved: Set<String>,
): String {
    for (index in 1..1000) {
        val candidate = if (index == 1) stem else "$stem ($index)"
        val targets = keys.map { File(folder, downloadFileName(candidate, it)) }
        if (targets.any { it.name in reserved || it.exists() }) continue
        val created = mutableListOf<File>()
        try {
            for (file in targets) {
                if (!file.createNewFile()) break
                created.add(file)
            }
            if (created.size == targets.size) return candidate
        } finally {
            // A competing publisher may have claimed one of the names.
            if (created.size != targets.size) created.forEach { it.delete() }
        }
    }
    throw IOException("同名文件过多，请更换下载文件夹")
}
