package com.junkfood.seal

import com.junkfood.seal.util.ReleaseVersion
import com.junkfood.seal.util.transferFiles
import java.io.IOException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ReleaseRegressionTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun channelsCannotCollide() {
        val ordered = listOf("1.0.0-alpha.11", "1.0.0-beta.1", "1.0.0-rc.10", "v1.0.0", "1.0.1")
        val versions = ordered.map { checkNotNull(ReleaseVersion.parse(it)) }
        assertTrue(versions.zipWithNext().all { (a, b) -> a < b })
    }

    @Test fun invalidTagsAreIgnored() {
        assertNull(ReleaseVersion.parse("1.0.0-unknown.3"))
        assertNull(ReleaseVersion.parse("v99999999999999.0.1"))
        assertNull(ReleaseVersion.parse(null))
    }

    @Test fun failedTransferPreservesSource() {
        val dir = temp.newFolder()
        val file = dir.resolve("example").apply { writeText("original") }
        assertThrows(IOException::class.java) { transferFiles(dir) { throw IOException() } }
        assertEquals("original", file.readText())
    }

    @Test fun partialCopyPreservesUnfinishedFile() {
        val dir = temp.newFolder()
        repeat(2) { dir.resolve("$it").writeText("data") }
        var copied = 0
        assertThrows(IOException::class.java) {
            transferFiles(dir) { if (copied++ == 0) "saved" else throw IOException() }
        }
        assertEquals("data", dir.listFiles()!!.single().readText())
    }

    @Test fun successRemovesOnlyTransferredFiles() {
        val dir = temp.newFolder()
        dir.resolve("example").writeText("test")
        assertEquals(listOf("test"), transferFiles(dir) { it.readText() })
        assertFalse(dir.exists())
    }
}
