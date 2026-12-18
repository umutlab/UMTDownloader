package com.junkfood.seal.util

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import com.junkfood.seal.BuildConfig
import androidx.core.content.FileProvider
import com.junkfood.seal.App
import com.junkfood.seal.App.Companion.context
import com.junkfood.seal.R
import com.junkfood.seal.util.FileUtil.getFileProvider
import com.junkfood.seal.util.PreferenceUtil.getInt
import com.junkfood.seal.util.PreferenceUtil.updateLong
import com.yausername.youtubedl_android.YoutubeDL
import java.io.File
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.ResponseBody

object UpdateUtil {

    private const val OWNER = "umutlab"
    private const val REPO = "UMTDownloader"
    private val client = OkHttpClient()
    private val requestForReleases =
        Request.Builder().url("https://api.github.com/repos/${OWNER}/${REPO}/releases").build()

    private val jsonFormat = Json { ignoreUnknownKeys = true }

    suspend fun updateYtDlp(): YoutubeDL.UpdateStatus? =
        withContext(Dispatchers.IO) {
            val channel =
                when (YT_DLP_UPDATE_CHANNEL.getInt()) {
                    YT_DLP_NIGHTLY -> YoutubeDL.UpdateChannel.NIGHTLY
                    else -> YoutubeDL.UpdateChannel.STABLE
                }

            YoutubeDL.getInstance()
                .updateYoutubeDL(appContext = context, updateChannel = channel)
                .also {
                    if (it == YoutubeDL.UpdateStatus.DONE) {
                        YoutubeDL.getInstance().version(context)?.let {
                            PreferenceUtil.encodeString(YT_DLP_VERSION, it)
                        }
                    }
                    val now = System.currentTimeMillis()
                    YT_DLP_UPDATE_TIME.updateLong(now)
                }
        }

    private fun getLatestRelease(): Release? =
        client.newCall(requestForReleases).execute().use { response ->
            check(response.isSuccessful) { "GitHub HTTP ${response.code}" }
            val releaseList = jsonFormat.decodeFromString<List<Release>>(response.body.string())
            val stable = UPDATE_CHANNEL.getInt() == STABLE
            releaseList.filter { it.draft != true && it.tagName != "v2.0.0-alpha.5" }
                .mapNotNull { release ->
                    val version = ReleaseVersion.parse(release.tagName) ?: return@mapNotNull null
                    if (stable && (release.preRelease == true || !version.stable)) null
                    else version to release
                }
                .maxByOrNull { it.first }?.second
        }

    fun checkForUpdate(): Release? {
        val current = ReleaseVersion.parse(BuildConfig.VERSION_NAME) ?: return null
        val latest = getLatestRelease() ?: return null
        return latest.takeIf { checkNotNull(ReleaseVersion.parse(it.tagName)) > current }
    }

    @Suppress("DEPRECATION")
    private fun Context.verifyUpdate(file: File, tag: String? = null) {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
        val apk = checkNotNull(packageManager.getPackageArchiveInfo(file.absolutePath, flags))
        val installed = packageManager.getPackageInfo(packageName, flags)
        check(apk.packageName == packageName && apk.versionCode > installed.versionCode)
        if (tag != null) check(apk.versionName == tag.removePrefix("v"))
        fun signers(info: android.content.pm.PackageInfo) =
            if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners
            else info.signatures
        val expected = checkNotNull(signers(installed)).toSet()
        check(expected.isNotEmpty() && signers(apk)?.toSet() == expected)
    }
    private fun Context.getLatestApk() = File(cacheDir, "updates/latest.apk")

    fun installLatestApk(context: Context = App.context) =
        context.run {
            kotlin
                .runCatching {
                    verifyUpdate(getLatestApk())
                    val contentUri =
                        FileProvider.getUriForFile(this, getFileProvider(), getLatestApk())
                    val intent =
                        Intent(Intent.ACTION_VIEW).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                        }
                    startActivity(intent)
                }
                .onFailure { throwable: Throwable ->
                    throwable.printStackTrace()
                    ToastUtil.makeToast(R.string.app_update_failed)
                }
        }

    fun deleteOutdatedApk(context: Context = App.context) {
        val apk = context.getLatestApk()
        if (apk.exists() && runCatching { context.verifyUpdate(apk) }.isFailure) apk.delete()
    }

    fun downloadApk(context: Context = App.context, release: Release): Flow<DownloadStatus> =
        flow<DownloadStatus> {
            val tag = checkNotNull(release.tagName)
            checkNotNull(ReleaseVersion.parse(tag))
            val target = context.getLatestApk()
            if (target.exists() && runCatching { context.verifyUpdate(target, tag) }.isSuccess) {
                emit(DownloadStatus.Finished(target))
                return@flow
            }
            val url = checkNotNull(release.apkUrl(Build.SUPPORTED_ABIS.first()))
            val request = Request.Builder().url(url).build()
            emit(DownloadStatus.Progress(0))
            target.parentFile?.mkdirs()
            val part = File.createTempFile("update-", ".apk", target.parentFile)
            try {
                client.newCall(request).execute().use { response ->
                    check(response.isSuccessful) { "APK HTTP ${response.code}" }
                    emitAll(response.body.downloadFileWithProgress(part))
                }
                context.verifyUpdate(part, tag)
                kotlinx.coroutines.currentCoroutineContext().ensureActive()
                check(part.renameTo(target))
                emit(DownloadStatus.Finished(target))
            } finally {
                part.delete()
            }
        }.flowOn(Dispatchers.IO).distinctUntilChanged()

    private fun ResponseBody.downloadFileWithProgress(file: File): Flow<DownloadStatus> =
        flow<DownloadStatus> {
            val length = contentLength()
            var copied = 0L
            byteStream().use { input ->
                file.outputStream().use { output ->
                    val buffer = ByteArray(32 * 1024)
                    while (true) {
                        kotlinx.coroutines.currentCoroutineContext().ensureActive()
                        val count = input.read(buffer)
                        if (count == -1) break
                        output.write(buffer, 0, count)
                        copied += count
                        if (length > 0) emit(DownloadStatus.Progress((copied * 100 / length).toInt()))
                    }
                }
            }
            check(copied > 0 && (length < 0 || length == copied))
        }.distinctUntilChanged()
    @Serializable
    data class Release(
        @SerialName("html_url") val htmlUrl: String? = null,
        @SerialName("tag_name") val tagName: String? = null,
        val name: String? = null,
        val draft: Boolean? = null,
        @SerialName("prerelease") val preRelease: Boolean? = null,
        @SerialName("created_at") val createdAt: String? = null,
        @SerialName("published_at") val publishedAt: String? = null,
        val assets: List<AssetsItem>? = null,
        val body: String? = null,
    ) {
        fun apkUrl(abi: String): String? {
            val candidates = assets.orEmpty().filter {
                it.browserDownloadUrl?.startsWith("https://github.com/umutlab/UMTDownloader/releases/download/") == true
            }
            fun findApk(arch: String) =
                candidates.firstOrNull { it.name?.endsWith("-$arch.apk") == true }?.browserDownloadUrl
            return findApk(abi) ?: findApk("universal")
        }
    }

    @Serializable
    data class AssetsItem(
        val name: String? = null,
        @SerialName("content_type") val contentType: String? = null,
        val size: Int? = null,
        @SerialName("download_count") val downloadCount: Int? = null,
        @SerialName("created_at") val createdAt: String? = null,
        @SerialName("updated_at") val updatedAt: String? = null,
        @SerialName("browser_download_url") val browserDownloadUrl: String? = null,
    )

    sealed class DownloadStatus {
        object NotYet : DownloadStatus()

        data class Progress(val percent: Int) : DownloadStatus()

        data class Finished(val file: File) : DownloadStatus()
    }

}
