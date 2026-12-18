package com.junkfood.seal.util

import java.io.File

/** A failed copy must leave its source and all unprocessed files available for recovery. */
internal fun transferFiles(directory: File, copy: (File) -> String): List<String> {
    val root = directory.canonicalFile
    require(root.isDirectory)
    val results = mutableListOf<String>()
    root.walkBottomUp().onEnter { it.canonicalFile == it.absoluteFile }
        .onFail { _, error -> throw error }
        .forEach { file ->
            require(file.canonicalFile == file.absoluteFile)
            if (file.isFile) {
                val destination = copy(file)
                check(destination.isNotBlank())
                results.add(destination)
                file.delete()
            } else if (file != root) {
                file.delete()
            }
        }
    check(results.isNotEmpty())
    root.delete() // Only removes an empty directory.
    return results
}
