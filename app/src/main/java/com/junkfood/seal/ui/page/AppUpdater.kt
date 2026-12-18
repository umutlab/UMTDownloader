package com.junkfood.seal.ui.page

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.junkfood.seal.util.PreferenceUtil
import com.junkfood.seal.util.UpdateUtil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun AppUpdater() {
    var release by remember { mutableStateOf<UpdateUtil.Release?>(null) }
    LaunchedEffect(Unit) {
        if (PreferenceUtil.isAutoUpdateEnabled() && PreferenceUtil.isNetworkAvailableForDownload()) {
            release = withContext(Dispatchers.IO) {
                runCatching { UpdateUtil.checkForUpdate() }.getOrNull()
            }
        }
    }
    release?.let { UpdateDialog(onDismissRequest = { release = null }, release = it) }
}
