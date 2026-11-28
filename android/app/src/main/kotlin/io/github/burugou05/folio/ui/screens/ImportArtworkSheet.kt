package io.github.burugou05.folio.ui.screens

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.InputChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import io.github.burugou05.folio.model.WorkKind
import io.github.burugou05.folio.ui.FolioViewModel
import io.github.burugou05.folio.ui.PendingImportPayload

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ImportArtworkSheet(
    viewModel: FolioViewModel,
    payload: PendingImportPayload,
    onDismiss: () -> Unit
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var importAsSingle by remember(payload) { mutableStateOf(true) }
    var title by remember(payload) { mutableStateOf(payload.suggestedTitle) }
    var artist by remember(payload) { mutableStateOf(payload.suggestedArtist) }
    var workKind by remember(payload) { mutableStateOf(WorkKind.ORIGINAL) }
    var sourceSeries by remember(payload) { mutableStateOf("") }
    var characters by remember(payload) { mutableStateOf(emptyList<String>()) }
    var tags by remember(payload) { mutableStateOf(emptyList<String>()) }
    var sourceUrl by remember(payload) { mutableStateOf(payload.suggestedSourceUrl) }
    var sourceLabel by remember(payload) { mutableStateOf(payload.suggestedSourceLabel) }
    var note by remember(payload) { mutableStateOf(payload.suggestedNote) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "作品を追加 (${payload.totalCount}枚)",
                    style = MaterialTheme.typography.titleLarge
                )
                TextButton(onClick = onDismiss) {
                    Text("キャンセル")
                }
            }

            // Selected image preview strip
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                payload.uris.forEach { uri ->
                    AsyncImage(
                        model = uri,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .size(72.dp)
                            .clip(RoundedCornerShape(10.dp))
                    )
                }
                payload.files.forEach { file ->
                    AsyncImage(
                        model = file,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .size(72.dp)
                            .clip(RoundedCornerShape(10.dp))
                    )
                }
            }

            if (payload.totalCount > 1) {
                Column {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        RadioButton(selected = importAsSingle, onClick = { importAsSingle = true })
                        Text("1つの作品としてまとめる（複数枚）", style = MaterialTheme.typography.bodyMedium)
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        RadioButton(selected = !importAsSingle, onClick = { importAsSingle = false })
                        Text("1枚ずつ別の作品として登録", style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }

            HorizontalDivider()

            if (importAsSingle || payload.totalCount <= 1) {
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    label = { Text("タイトル（空欄時はファイル名）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            }

            OutlinedTextField(
                value = artist,
                onValueChange = { artist = it },
                label = { Text("作者") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
            if (viewModel.allArtists.isNotEmpty()) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    viewModel.allArtists.take(8).forEach { (name, _) ->
                        AssistChip(onClick = { artist = name }, label = { Text(name) })
                    }
                }
            }

            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                WorkKind.entries.forEachIndexed { index, kind ->
                    SegmentedButton(
                        selected = workKind == kind,
                        onClick = { workKind = kind },
                        shape = SegmentedButtonDefaults.itemShape(index, WorkKind.entries.size)
                    ) {
                        Text(kind.displayName)
                    }
                }
            }

            if (workKind == WorkKind.DERIVATIVE) {
                OutlinedTextField(
                    value = sourceSeries,
                    onValueChange = { sourceSeries = it },
                    label = { Text("元作品") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                if (viewModel.allSeries.isNotEmpty()) {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        viewModel.allSeries.take(8).forEach { (name, _) ->
                            AssistChip(onClick = { sourceSeries = name }, label = { Text(name) })
                        }
                    }
                }
            }

            ChipInputSection(
                title = "キャラクター",
                items = characters,
                suggestions = viewModel.allCharacters.map { it.first },
                onAdd = { item -> if (item !in characters) characters = characters + item },
                onRemove = { item -> characters = characters - item }
            )

            ChipInputSection(
                title = "タグ",
                items = tags,
                suggestions = viewModel.allTags.map { it.first },
                onAdd = { item -> if (item !in tags) tags = tags + item },
                onRemove = { item -> tags = tags - item }
            )

            OutlinedTextField(
                value = sourceUrl,
                onValueChange = { sourceUrl = it },
                label = { Text("元リンク（pixiv / X など）") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
            OutlinedTextField(
                value = sourceLabel,
                onValueChange = { sourceLabel = it },
                label = { Text("リンク表示名（任意）") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )

            if (importAsSingle || payload.totalCount <= 1) {
                OutlinedTextField(
                    value = note,
                    onValueChange = { note = it },
                    label = { Text("メモ") },
                    minLines = 2,
                    maxLines = 4,
                    modifier = Modifier.fillMaxWidth()
                )
            }

            Spacer(Modifier.height(4.dp))

            Button(
                onClick = {
                    viewModel.createArtwork(
                        payload = payload,
                        title = title,
                        artist = artist,
                        workKind = workKind,
                        sourceSeries = sourceSeries,
                        characters = characters,
                        tags = tags,
                        sourceUrl = sourceUrl,
                        sourceLabel = sourceLabel,
                        note = note,
                        importAsSingle = importAsSingle
                    )
                },
                modifier = Modifier.fillMaxWidth()
            ) {
                Text("ライブラリに追加")
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ChipInputSection(
    title: String,
    items: List<String>,
    suggestions: List<String>,
    onAdd: (String) -> Unit,
    onRemove: (String) -> Unit
) {
    var draft by remember { mutableStateOf("") }

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.labelLarge)
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            OutlinedTextField(
                value = draft,
                onValueChange = { draft = it },
                placeholder = { Text("入力して追加（カンマ区切り可）") },
                singleLine = true,
                modifier = Modifier.weight(1f)
            )
            TextButton(
                onClick = {
                    draft.split(',', '、').map { it.trim() }.filter { it.isNotEmpty() }.forEach(onAdd)
                    draft = ""
                },
                enabled = draft.isNotBlank()
            ) {
                Text("追加")
            }
        }

        if (items.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items.forEach { item ->
                    InputChip(
                        selected = true,
                        onClick = { onRemove(item) },
                        label = { Text(item) },
                        trailingIcon = {
                            Icon(
                                imageVector = Icons.Outlined.Close,
                                contentDescription = "削除",
                                modifier = Modifier.size(16.dp)
                            )
                        }
                    )
                }
            }
        }

        val unusedSuggestions = suggestions.filter { it !in items }.take(8)
        if (unusedSuggestions.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                unusedSuggestions.forEach { suggestion ->
                    FilterChip(
                        selected = false,
                        onClick = { onAdd(suggestion) },
                        label = { Text("+ $suggestion") }
                    )
                }
            }
        }
    }
}
