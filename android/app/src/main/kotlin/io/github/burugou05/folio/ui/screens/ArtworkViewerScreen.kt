package io.github.burugou05.folio.ui.screens

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Fullscreen
import androidx.compose.material.icons.outlined.FullscreenExit
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.outlined.ViewCarousel
import androidx.compose.material.icons.outlined.ViewDay
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import io.github.burugou05.folio.model.Artwork
import io.github.burugou05.folio.model.ViewerLayoutMode
import io.github.burugou05.folio.model.WorkKind
import io.github.burugou05.folio.ui.FolioViewModel
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ArtworkViewerScreen(
    viewModel: FolioViewModel,
    artwork: Artwork,
    isExpandedWidth: Boolean,
    onBack: () -> Unit
) {
    var layoutMode by remember { mutableStateOf(ViewerLayoutMode.VERTICAL_SCROLL) }
    var isFullScreen by remember { mutableStateOf(false) }
    var showInspectorSheet by remember { mutableStateOf(false) }
    var showTwoPaneInspector by remember { mutableStateOf(true) }
    var showDeleteDialog by remember { mutableStateOf(false) }

    var currentPageIndex by remember(artwork.id) { mutableIntStateOf(0) }
    val scrollListState = rememberLazyListState()
    val pagerState = rememberPagerState(initialPage = 0, pageCount = { artwork.pages.size.coerceAtLeast(1) })
    val scope = rememberCoroutineScope()

    LaunchedEffect(artwork.pages.size) {
        if (currentPageIndex >= artwork.pages.size) {
            currentPageIndex = (artwork.pages.size - 1).coerceAtLeast(0)
        }
    }

    LaunchedEffect(pagerState.currentPage) {
        if (layoutMode == ViewerLayoutMode.SINGLE_PAGE) {
            currentPageIndex = pagerState.currentPage
        }
    }

    Scaffold(
        topBar = {
            if (!isFullScreen) {
                TopAppBar(
                    title = {
                        Column {
                            Text(
                                artwork.displayTitle,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                if (artwork.workKind == WorkKind.DERIVATIVE && artwork.sourceSeries.isNotEmpty()) {
                                    "${artwork.displayArtist} / ${artwork.sourceSeries}"
                                } else {
                                    artwork.displayArtist
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    },
                    navigationIcon = {
                        IconButton(onClick = onBack) {
                            Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "戻る")
                        }
                    },
                    actions = {
                        IconButton(onClick = { viewModel.toggleFavorite(artwork.id) }) {
                            Icon(
                                imageVector = if (artwork.isFavorite) Icons.Outlined.Star else Icons.Outlined.StarBorder,
                                contentDescription = "お気に入り",
                                tint = if (artwork.isFavorite) Color(0xFFE5A913) else MaterialTheme.colorScheme.onSurface
                            )
                        }
                        IconButton(
                            onClick = {
                                layoutMode = if (layoutMode == ViewerLayoutMode.VERTICAL_SCROLL) {
                                    ViewerLayoutMode.SINGLE_PAGE
                                } else {
                                    ViewerLayoutMode.VERTICAL_SCROLL
                                }
                            }
                        ) {
                            Icon(
                                imageVector = if (layoutMode == ViewerLayoutMode.VERTICAL_SCROLL) {
                                    Icons.Outlined.ViewCarousel
                                } else {
                                    Icons.Outlined.ViewDay
                                },
                                contentDescription = "表示モード切替"
                            )
                        }
                        IconButton(onClick = { isFullScreen = true }) {
                            Icon(Icons.Outlined.Fullscreen, contentDescription = "全画面表示")
                        }
                        IconButton(
                            onClick = {
                                if (isExpandedWidth) {
                                    showTwoPaneInspector = !showTwoPaneInspector
                                } else {
                                    showInspectorSheet = true
                                }
                            }
                        ) {
                            Icon(Icons.Outlined.Info, contentDescription = "作品情報")
                        }
                    }
                )
            }
        }
    ) { innerPadding ->
        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
        ) {
            // Canvas
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .background(if (isFullScreen) Color.Black else MaterialTheme.colorScheme.background)
            ) {
                if (artwork.pages.isEmpty()) {
                    Text(
                        "画像がありません",
                        modifier = Modifier.align(Alignment.Center),
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                } else if (layoutMode == ViewerLayoutMode.VERTICAL_SCROLL) {
                    LazyColumn(
                        state = scrollListState,
                        contentPadding = PaddingValues(vertical = 12.dp, horizontal = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier
                            .fillMaxSize()
                            .pointerInput(Unit) {
                                detectTapGestures(onTap = { isFullScreen = !isFullScreen })
                            }
                    ) {
                        itemsIndexed(artwork.pages, key = { _, p -> p.id }) { _, page ->
                            ZoomablePageImage(
                                model = viewModel.storage.fileFor(page),
                                allowHorizontalSwipe = false,
                                onSingleTap = { isFullScreen = !isFullScreen },
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                    }
                } else {
                    HorizontalPager(
                        state = pagerState,
                        modifier = Modifier.fillMaxSize()
                    ) { pageIndex ->
                        val page = artwork.pages[pageIndex]
                        Box(
                            modifier = Modifier.fillMaxSize(),
                            contentAlignment = Alignment.Center
                        ) {
                            ZoomablePageImage(
                                model = viewModel.storage.fileFor(page),
                                allowHorizontalSwipe = true,
                                onSingleTap = { isFullScreen = !isFullScreen },
                                modifier = Modifier.fillMaxSize()
                            )
                        }
                    }
                }

                // Bottom page indicator pill
                if (artwork.pages.size > 1 && !isFullScreen) {
                    Surface(
                        shape = CircleShape,
                        tonalElevation = 4.dp,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = 16.dp)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            val displayIndex = if (layoutMode == ViewerLayoutMode.SINGLE_PAGE) {
                                pagerState.currentPage + 1
                            } else {
                                scrollListState.firstVisibleItemIndex + 1
                            }
                            Text(
                                "$displayIndex / ${artwork.pages.size}",
                                style = MaterialTheme.typography.labelMedium
                            )
                        }
                    }
                }

                if (isFullScreen) {
                    Surface(
                        shape = CircleShape,
                        color = Color.Black.copy(alpha = 0.55f),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(16.dp)
                    ) {
                        IconButton(onClick = { isFullScreen = false }) {
                            Icon(
                                Icons.Outlined.FullscreenExit,
                                contentDescription = "全画面を終了",
                                tint = Color.White
                            )
                        }
                    }
                }
            }

            // Tablet / Foldable 2-pane inspector
            if (isExpandedWidth && !isFullScreen && showTwoPaneInspector) {
                VerticalDivider()
                ArtworkInspectorContent(
                    viewModel = viewModel,
                    artwork = artwork,
                    currentPageIndex = currentPageIndex,
                    onJumpToPage = { idx ->
                        currentPageIndex = idx
                        scope.launch {
                            if (layoutMode == ViewerLayoutMode.SINGLE_PAGE) {
                                pagerState.animateScrollToPage(idx)
                            } else {
                                scrollListState.animateScrollToItem(idx)
                            }
                        }
                    },
                    onRequestDelete = { showDeleteDialog = true },
                    modifier = Modifier
                        .width(340.dp)
                        .fillMaxHeight()
                        .verticalScroll(rememberScrollState())
                        .padding(16.dp)
                )
            }
        }
    }

    // Mobile modal inspector sheet
    if (!isExpandedWidth && showInspectorSheet) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { showInspectorSheet = false },
            sheetState = sheetState
        ) {
            ArtworkInspectorContent(
                viewModel = viewModel,
                artwork = artwork,
                currentPageIndex = currentPageIndex,
                onJumpToPage = { idx ->
                    currentPageIndex = idx
                    showInspectorSheet = false
                    scope.launch {
                        if (layoutMode == ViewerLayoutMode.SINGLE_PAGE) {
                            pagerState.animateScrollToPage(idx)
                        } else {
                            scrollListState.animateScrollToItem(idx)
                        }
                    }
                },
                onRequestDelete = {
                    showInspectorSheet = false
                    showDeleteDialog = true
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .imePadding()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp)
                    .padding(bottom = 28.dp)
            )
        }
    }

    if (showDeleteDialog) {
        AlertDialog(
            onDismissRequest = { showDeleteDialog = false },
            title = { Text("「${artwork.displayTitle}」を削除しますか？") },
            text = { Text("端末内のコピー画像とメタデータが削除されます。") },
            confirmButton = {
                TextButton(onClick = {
                    showDeleteDialog = false
                    viewModel.deleteArtwork(artwork.id)
                }) {
                    Text("削除", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteDialog = false }) {
                    Text("キャンセル")
                }
            }
        )
    }
}

@Composable
private fun ZoomablePageImage(
    model: Any,
    allowHorizontalSwipe: Boolean,
    onSingleTap: () -> Unit,
    modifier: Modifier = Modifier
) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    val transformState = rememberTransformableState { zoomChange, panChange, _ ->
        val nextScale = (scale * zoomChange).coerceIn(1f, 4f)
        scale = nextScale
        offset = if (nextScale > 1f) offset + panChange else Offset.Zero
    }

    val gestureModifier = if (!allowHorizontalSwipe || scale > 1.02f) {
        modifier
            .transformable(state = transformState)
            .pointerInput(Unit) {
                detectTapGestures(
                    onDoubleTap = {
                        if (scale > 1.1f) {
                            scale = 1f
                            offset = Offset.Zero
                        } else {
                            scale = 2.2f
                        }
                    },
                    onTap = { onSingleTap() }
                )
            }
    } else {
        modifier.pointerInput(Unit) {
            detectTapGestures(
                onDoubleTap = { scale = 2.2f },
                onTap = { onSingleTap() }
            )
        }
    }

    AsyncImage(
        model = model,
        contentDescription = null,
        contentScale = ContentScale.Fit,
        modifier = gestureModifier.graphicsLayer {
            scaleX = scale
            scaleY = scale
            translationX = offset.x
            translationY = offset.y
        }
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ArtworkInspectorContent(
    viewModel: FolioViewModel,
    artwork: Artwork,
    currentPageIndex: Int,
    onJumpToPage: (Int) -> Unit,
    onRequestDelete: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current

    var title by remember(artwork.id, artwork.title) { mutableStateOf(artwork.title) }
    var artist by remember(artwork.id, artwork.artist) { mutableStateOf(artwork.artist) }
    var sourceSeries by remember(artwork.id, artwork.sourceSeries) { mutableStateOf(artwork.sourceSeries) }
    var note by remember(artwork.id, artwork.note) { mutableStateOf(artwork.note) }
    var newLinkUrl by remember { mutableStateOf("") }
    var newLinkLabel by remember { mutableStateOf("") }

    val appendPicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickMultipleVisualMedia(maxItems = 30)
    ) { uris ->
        if (uris.isNotEmpty()) {
            viewModel.appendPagesFromUris(artwork.id, uris)
        }
    }

    Column(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Quick actions
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(
                onClick = { viewModel.findSimilarArtworks(artwork.id) },
                modifier = Modifier.weight(1f)
            ) {
                Icon(Icons.Outlined.GridView, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text("似たイラスト")
            }
            OutlinedButton(
                onClick = {
                    appendPicker.launch(
                        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
                    )
                },
                modifier = Modifier.weight(1f)
            ) {
                Icon(Icons.Outlined.AddPhotoAlternate, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text("ページ追加")
            }
        }

        // Pages strip & reorder
        if (artwork.pages.isNotEmpty()) {
            Text("ページ (${artwork.pages.size})", style = MaterialTheme.typography.labelLarge)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                itemsIndexed(artwork.pages, key = { _, p -> p.id }) { idx, page ->
                    val isSelected = idx == currentPageIndex
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        AsyncImage(
                            model = viewModel.storage.fileFor(page),
                            contentDescription = "ページ ${idx + 1}",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .size(width = 64.dp, height = 80.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .border(
                                    width = if (isSelected) 2.dp else 0.5.dp,
                                    color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                                    shape = RoundedCornerShape(8.dp)
                                )
                                .clickable { onJumpToPage(idx) }
                        )
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            IconButton(
                                onClick = { viewModel.movePage(artwork.id, idx, idx - 1) },
                                enabled = idx > 0,
                                modifier = Modifier.size(24.dp)
                            ) {
                                Icon(Icons.AutoMirrored.Outlined.KeyboardArrowLeft, contentDescription = "前へ", modifier = Modifier.size(16.dp))
                            }
                            Text("${idx + 1}", style = MaterialTheme.typography.labelSmall)
                            IconButton(
                                onClick = { viewModel.movePage(artwork.id, idx, idx + 1) },
                                enabled = idx < artwork.pages.lastIndex,
                                modifier = Modifier.size(24.dp)
                            ) {
                                Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, contentDescription = "次へ", modifier = Modifier.size(16.dp))
                            }
                        }
                        if (artwork.pages.size > 1) {
                            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                if (idx != 0) {
                                    TextButton(
                                        onClick = { viewModel.setCoverPage(artwork.id, page.id) },
                                        contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                                    ) {
                                        Text("表紙", style = MaterialTheme.typography.labelSmall)
                                    }
                                }
                                TextButton(
                                    onClick = { viewModel.removePage(artwork.id, page.id) },
                                    contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                                ) {
                                    Text("削除", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.error)
                                }
                            }
                        }
                    }
                }
            }
        }

        HorizontalDivider()

        OutlinedTextField(
            value = title,
            onValueChange = {
                title = it
                viewModel.updateArtwork(artwork.copy(title = it))
            },
            label = { Text("タイトル") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth()
        )

        OutlinedTextField(
            value = artist,
            onValueChange = {
                artist = it
                viewModel.updateArtwork(artwork.copy(artist = it))
            },
            label = { Text("作者") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth()
        )

        SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
            WorkKind.entries.forEachIndexed { index, kind ->
                SegmentedButton(
                    selected = artwork.workKind == kind,
                    onClick = { viewModel.updateArtwork(artwork.copy(workKind = kind)) },
                    shape = SegmentedButtonDefaults.itemShape(index, WorkKind.entries.size)
                ) {
                    Text(kind.displayName)
                }
            }
        }

        if (artwork.workKind == WorkKind.DERIVATIVE) {
            OutlinedTextField(
                value = sourceSeries,
                onValueChange = {
                    sourceSeries = it
                    viewModel.updateArtwork(artwork.copy(sourceSeries = it))
                },
                label = { Text("元作品") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
        }

        ChipInputSection(
            title = "キャラクター",
            items = artwork.characters,
            suggestions = viewModel.allCharacters.map { it.first },
            onAdd = { viewModel.addCharacter(artwork.id, it) },
            onRemove = { viewModel.removeCharacter(artwork.id, it) }
        )

        ChipInputSection(
            title = "タグ",
            items = artwork.tags,
            suggestions = viewModel.allTags.map { it.first },
            onAdd = { viewModel.addTag(artwork.id, it) },
            onRemove = { viewModel.removeTag(artwork.id, it) }
        )

        // Source links
        Text("元リンク", style = MaterialTheme.typography.labelLarge)
        artwork.sourceLinks.forEach { link ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                AssistChip(
                    onClick = {
                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link.normalizedUrlString)))
                    },
                    label = {
                        Text(
                            "${link.platformName}: ${link.urlString}",
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    },
                    leadingIcon = { Icon(Icons.AutoMirrored.Outlined.OpenInNew, contentDescription = null, modifier = Modifier.size(16.dp)) },
                    modifier = Modifier.weight(1f)
                )
                IconButton(onClick = { viewModel.removeSourceLink(artwork.id, link.id) }) {
                    Icon(Icons.Outlined.Close, contentDescription = "リンクを削除", modifier = Modifier.size(18.dp))
                }
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            OutlinedTextField(
                value = newLinkUrl,
                onValueChange = { newLinkUrl = it },
                placeholder = { Text("URLを追加") },
                singleLine = true,
                modifier = Modifier.weight(1f)
            )
            TextButton(
                onClick = {
                    viewModel.addSourceLink(artwork.id, newLinkUrl, newLinkLabel)
                    newLinkUrl = ""
                    newLinkLabel = ""
                },
                enabled = newLinkUrl.isNotBlank()
            ) {
                Text("追加")
            }
        }

        OutlinedTextField(
            value = note,
            onValueChange = {
                note = it
                viewModel.updateArtwork(artwork.copy(note = it))
            },
            label = { Text("メモ") },
            minLines = 2,
            maxLines = 5,
            modifier = Modifier.fillMaxWidth()
        )

        HorizontalDivider()

        TextButton(
            onClick = onRequestDelete,
            modifier = Modifier.fillMaxWidth()
        ) {
            Icon(Icons.Outlined.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.error)
            Spacer(Modifier.width(6.dp))
            Text("この作品を削除", color = MaterialTheme.colorScheme.error)
        }
    }
}
