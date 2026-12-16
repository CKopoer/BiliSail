package dev.bilisail.bilisail

import java.io.File
import java.io.IOException

private fun validateDownloadStem(stem: String) {
    require(stem.isNotBlank() && !stem.startsWith('.') &&
        stem.none { it.isISOControl() || it in "<>:\"/\\|?*" })
}

/** Keep the journal's media keys independent of the names visible in shared storage. */
internal fun downloadFileName(stem: String, key: String): String {
    validateDownloadStem(stem)
    val suffix = when (key) {
        "video.m4s", "audio.m4s" -> key
        "media.mp4", "media.mkv" -> key.substringAfter('.')
        else -> throw IllegalArgumentException()
    }
    val name = "$stem.$suffix"
    require(name.toByteArray().size <= 255)
    return name
}

internal fun downloadFolderName(stem: String, index: Int): String {
    validateDownloadStem(stem)
    require(index in 1..1000)
    val name = if (index == 1) stem else "$stem ($index)"
    require(name.toByteArray().size <= 255)
    return name
}

/** mkdir claims a fresh folder without merging with another task or user files. */
internal fun reserveDownloadFolder(parent: File, stem: String, reserved: Set<String>): Int {
    for (index in 1..1000) {
        val name = downloadFolderName(stem, index)
        if (name in reserved) continue
        val folder = File(parent, name)
        if (folder.mkdir()) return index
        if (!folder.exists()) throw IOException("无法创建下载文件夹，请检查权限或剩余空间")
    }
    throw IOException("同名文件夹过多，请更换下载目录")
}
