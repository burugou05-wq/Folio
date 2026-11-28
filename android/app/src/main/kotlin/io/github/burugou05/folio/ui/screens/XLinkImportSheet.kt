package io.github.burugou05.folio.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.unit.dp
import io.github.burugou05.folio.data.XMediaDownloader
import io.github.burugou05.folio.ui.FolioViewModel
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun XLinkImportSheet(
    viewModel: FolioViewModel,
    onDismiss: () -> Unit
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    var inputText by remember(viewModel.prefilledXInput) {
        val initial = viewModel.prefilledXInput.ifBlank {
            val clip = clipboard.getText()?.text.orEmpty()
            if (XMediaDownloader.containsXUrl(clip)) clip else ""
        }
        mutableStateOf(initial)
    }
    var quickAdd by remember { mutableStateOf(false) }
    var isDownloading by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .imePadding()
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("Xのリンクから作品を追加", style = MaterialTheme.typography.titleLarge)
                TextButton(
                    onClick = {
                        val clip = clipboard.getText()?.text.orEmpty().trim()
                        if (clip.isNotEmpty()) inputText = clip
                    }
                ) {
                    Text("貼付")
                }
            }

            Text(
                "x.com / twitter.com の投稿リンクまたは pbs.twimg.com の画像リンクを貼ると、オリジナル画質で取得して登録します。",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )

            OutlinedTextField(
                value = inputText,
                onValueChange = { inputText = it },
                label = { Text("URL") },
                placeholder = { Text("https://x.com/username/status/...") },
                minLines = 2,
                maxLines = 4,
                modifier = Modifier.fillMaxWidth()
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "編集画面を開かずそのまま追加",
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.weight(1f)
                )
                Switch(checked = quickAdd, onCheckedChange = { quickAdd = it })
            }

            if (isDownloading) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                    Text("画像を取得しています...", style = MaterialTheme.typography.bodyMedium)
                }
            }

            errorMsg?.let { msg ->
                Text(msg, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End
            ) {
                TextButton(onClick = onDismiss, enabled = !isDownloading) {
                    Text("キャンセル")
                }
                Button(
                    onClick = {
                        isDownloading = true
                        errorMsg = null
                        scope.launch {
                            val result = viewModel.downloadFromX(inputText)
                            isDownloading = false
                            result.onSuccess { downloaded ->
                                viewModel.prefilledXInput = ""
                                if (quickAdd) {
                                    viewModel.quickImportFromX(downloaded)
                                } else {
                                    viewModel.queueImportFromX(downloaded)
                                }
                                onDismiss()
                            }.onFailure { err ->
                                errorMsg = err.localizedMessage ?: "取得に失敗しました"
                            }
                        }
                    },
                    enabled = !isDownloading && inputText.isNotBlank()
                ) {
                    Text(if (quickAdd) "取得してすぐ追加" else "取得して次へ")
                }
            }
        }
    }
}
