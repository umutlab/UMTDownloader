package com.junkfood.seal

import com.junkfood.seal.util.UpdateUtil.AssetsItem
import com.junkfood.seal.util.UpdateUtil.Release
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UpdateAssetTest {
    private val base = "https://github.com/umutlab/UMTDownloader/releases/download/v1/"
    private fun asset(arch: String) = AssetsItem("UMTDownloader-$arch.apk", browserDownloadUrl = "$base$arch.apk")

    @Test fun selectsExactArchitectureThenUniversal() {
        val release = Release(assets = listOf(asset("universal"), asset("x86_64"), asset("x86")))
        assertEquals("${base}x86.apk", release.apkUrl("x86"))
        assertEquals("${base}universal.apk", release.apkUrl("arm64-v8a"))
    }

    @Test fun rejectsWrongSourceAndIncompatibleFiles() {
        val foreign = asset("universal").copy(browserDownloadUrl = "https://example.org/app.apk")
        assertNull(Release(assets = listOf(foreign, asset("x86_64"))).apkUrl("x86"))
        assertNull(Release().apkUrl("x86"))
    }
}
