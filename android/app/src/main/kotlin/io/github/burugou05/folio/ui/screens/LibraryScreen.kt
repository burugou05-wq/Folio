package io.github.burugou05.folio.ui.screens

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Book
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Collections
import androidx.compose.material.icons.outlined.Create
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.FilterNone
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Tag
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.NavigationDrawerItem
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
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import io.github.burugou05.folio.model.Artwork
import io.github.burugou05.folio.model.ArtworkSearchResult
import io.github.burugou05.folio.model.SearchMode
import io.github.burugou05.folio.model.SidebarFilter
import io.github.burugou05.folio.model.SortOrder
import io.github.burugou05.folio.model.WorkKind
import io.github.burugou05.folio.ui.FolioViewModel
import io.github.burugou05.folio.ui.PendingImportPayload
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LibraryScreen(
    viewModel: FolioViewModel,
    isExpandedWidth: Boolean
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val drawerState = rememberDrawerState(initialValue = DrawerValue.Closed)

    var showOverflowMenu by remember { mutableStateOf(false) }
    var showAddMethodSheet by remember { mutableStateOf(false) }
    var contextTargetArtwork by remember { mutableStateOf<Artwork?>(null) }
    var deleteConfirmArtwork by remember { mutableStateOf<Artwork?>(null) }

    val photoPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickMultipleVisualMedia(maxItems = 50)
    ) { uris ->
        if (uris.isNotEmpty()) {
            viewModel.clearPendingImport()
            viewModel.pendingImport = PendingImportPayload(uris = uris)
        }
    }

    ModalNavigationDrawer(
        drawerState = drawerState,
        drawerContent = {
            LibraryDrawerContent(
                viewModel = viewModel,
                onSelectFilter = { filter ->
                    viewModel.navigateToFilter(filter)
                    scope.launch { drawerState.close() }
                }
            )
        }
    ) {
        Scaffold(
            topBar = {
                TopAppBar(
                    title = {
                        Text(
                            text = viewModel.selectedFilter.title,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    },
                    navigationIcon = {
                        IconButton(onClick = { scope.launch { drawerState.open() } }) {
                            Icon(Icons.Outlined.Menu, contentDescription = "メニュー")
                        }
                    },
                    actions = {
                        IconButton(
                            onClick = {
                                if (viewModel.isSignedIn) {
                                    viewModel.syncWithGoogleDrive(userInitiated = true)
                                } else {
                                    viewModel.isSyncSheetVisible = true
                                }
                            },
                            enabled = !viewModel.isSyncing
                        ) {
                            if (viewModel.isSyncing) {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(20.dp),
                                    strokeWidth = 2.dp
                                )
                            } else {
                                Icon(
                                    imageVector = if (viewModel.isSignedIn) Icons.Outlined.Sync else Icons.Outlined.Cloud,
                                    contentDescription = "Google Drive 同期"
                                )
                            }
                        }

                        Box {
                            IconButton(onClick = { showOverflowMenu = true }) {
                                Icon(Icons.Outlined.MoreVert, contentDescription = "オプション")
                            }
                            DropdownMenu(
                                expanded = showOverflowMenu,
                                onDismissRequest = { showOverflowMenu = false }
                            ) {
                                Text(
                                    "並び順",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp)
                                )
                                SortOrder.entries.forEach { order ->
                                    DropdownMenuItem(
                                        text = { Text(order.title) },
                                        trailingIcon = {
                                            if (viewModel.sortOrder == order) {
                                                Icon(Icons.Outlined.Check, contentDescription = null)
                                            }
                                        },
                                        onClick = {
                                            viewModel.sortOrder = order
                                            showOverflowMenu = false
                                        }
                                    )
                                }
                                HorizontalDivider()
                                Text(
                                    "表示列数",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp)
                                )
                                listOf(2, 3, 4).forEach { cols ->
                                    DropdownMenuItem(
                                        text = { Text("${cols}列") },
                                        trailingIcon = {
                                            if (viewModel.gridColumns == cols) {
                                                Icon(Icons.Outlined.Check, contentDescription = null)
                                            }
                                        },
                                        onClick = {
                                            viewModel.gridColumns = cols
                                            showOverflowMenu = false
                                        }
                                    )
                                }
                                HorizontalDivider()
                                DropdownMenuItem(
                                    text = { Text("Google Drive 同期設定...") },
                                    leadingIcon = { Icon(Icons.Outlined.Sync, contentDescription = null) },
                                    onClick = {
                                        showOverflowMenu = false
                                        viewModel.isSyncSheetVisible = true
                                    }
                                )
                                DropdownMenuItem(
                                    text = { Text("AI検索インデックスを再構築") },
                                    leadingIcon = { Icon(Icons.Outlined.AutoAwesome, contentDescription = null) },
                                    onClick = {
                                        showOverflowMenu = false
                                        viewModel.reindexAllArtworks()
                                    }
                                )
                            }
                        }
                    }
                )
            },
            floatingActionButton = {
                FloatingActionButton(onClick = { showAddMethodSheet = true }) {
                    Icon(Icons.Outlined.Add, contentDescription = "作品を追加")
                }
            }
        ) { innerPadding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(innerPadding)
            ) {
                SearchAndModeBar(
                    searchText = viewModel.searchText,
                    searchMode = viewModel.searchMode,
                    onSearchTextChange = { viewModel.searchText = it },
                    onSearchModeChange = { viewModel.searchMode = it }
                )

                viewModel.similarityAnchorArtwork?.let { anchor ->
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceVariant,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                Icons.Outlined.FilterNone,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(
                                "「${anchor.displayTitle}」に似ている作品",
                                style = MaterialTheme.typography.bodySmall,
                                modifier = Modifier.weight(1f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            TextButton(onClick = { viewModel.clearSimilaritySearch() }) {
                                Text("解除")
                            }
                        }
                    }
                }

                val results = viewModel.filteredResults
                when {
                    viewModel.artworks.isEmpty() -> {
                        EmptyLibraryState(
                            onAddPhotos = {
                                photoPickerLauncher.launch(
                                    PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
                                )
                            },
                            onAddXLink = { viewModel.isXLinkSheetVisible = true },
                            modifier = Modifier.weight(1f)
                        )
                    }
                    results.isEmpty() -> {
                        EmptySearchState(
                            searchMode = viewModel.searchMode,
                            hasQuery = viewModel.searchText.isNotBlank(),
                            onClear = { viewModel.searchText = "" },
                            modifier = Modifier.weight(1f)
                        )
                    }
                    else -> {
                        val effectiveColumns = if (isExpandedWidth) {
                            maxOf(viewModel.gridColumns, 4)
                        } else {
                            viewModel.gridColumns
                        }
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(effectiveColumns),
                            contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 8.dp, bottom = 88.dp),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            verticalArrangement = Arrangement.spacedBy(14.dp),
                            modifier = Modifier.weight(1f)
                        ) {
                            items(results, key = { it.artwork.id }) { result ->
                                ArtworkGridCard(
                                    viewModel = viewModel,
                                    result = result,
                                    showMatchReason = viewModel.searchText.isNotBlank() || viewModel.similarityAnchorId != null,
                                    onClick = { viewModel.openArtwork(result.artwork.id) },
                                    onLongClick = { contextTargetArtwork = result.artwork }
                                )
                            }
                        }
                    }
                }

                // Compact status bar
                Surface(
                    tonalElevation = 1.dp,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            "${viewModel.filteredResults.size} 作品",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        if (viewModel.isIndexingInBackground) {
                            Text(
                                "AI検索インデックス作成中...",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        } else if (viewModel.isSyncing) {
                            Text(
                                "Drive 同期中...",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }

    // Add artwork chooser bottom sheet
    if (showAddMethodSheet) {
        ModalBottomSheet(onDismissRequest = { showAddMethodSheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 24.dp)
            ) {
                Text(
                    "作品を追加",
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp)
                )
                ListItem(
                    headlineContent = { Text("端末の画像から追加") },
                    supportingContent = { Text("複数選択で1つの作品にまとめられます") },
                    leadingContent = { Icon(Icons.Outlined.Image, contentDescription = null) },
                    modifier = Modifier.combinedClickable(onClick = {
                        showAddMethodSheet = false
                        photoPickerLauncher.launch(
                            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
                        )
                    })
                )
                ListItem(
                    headlineContent = { Text("Xのリンクから追加") },
                    supportingContent = { Text("投稿URL・画像URLからオリジナル画質で取得") },
                    leadingContent = { Icon(Icons.Outlined.Link, contentDescription = null) },
                    modifier = Modifier.combinedClickable(onClick = {
                        showAddMethodSheet = false
                        viewModel.isXLinkSheetVisible = true
                    })
                )
            }
        }
    }

    // Long-press artwork action sheet
    contextTargetArtwork?.let { artwork ->
        ModalBottomSheet(onDismissRequest = { contextTargetArtwork = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 24.dp)
            ) {
                Text(
                    artwork.displayTitle,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp)
                )
                ListItem(
                    headlineContent = { Text(if (artwork.isFavorite) "お気に入りから外す" else "お気に入りに追加") },
                    leadingContent = {
                        Icon(
                            if (artwork.isFavorite) Icons.Outlined.Star else Icons.Outlined.StarBorder,
                            contentDescription = null
                        )
                    },
                    modifier = Modifier.combinedClickable(onClick = {
                        viewModel.toggleFavorite(artwork.id)
                        contextTargetArtwork = null
                    })
                )
                ListItem(
                    headlineContent = { Text("似たイラストを探す") },
                    leadingContent = { Icon(Icons.Outlined.GridView, contentDescription = null) },
                    modifier = Modifier.combinedClickable(onClick = {
                        viewModel.findSimilarArtworks(artwork.id)
                        contextTargetArtwork = null
                    })
                )
                artwork.sourceLinks.firstOrNull()?.let { link ->
                    ListItem(
                        headlineContent = { Text("元リンクを開く (${link.platformName})") },
                        leadingContent = { Icon(Icons.AutoMirrored.Outlined.OpenInNew, contentDescription = null) },
                        modifier = Modifier.combinedClickable(onClick = {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link.normalizedUrlString)))
                            contextTargetArtwork = null
                        })
                    )
                }
                ListItem(
                    headlineContent = { Text("作品を削除", color = MaterialTheme.colorScheme.error) },
                    leadingContent = {
                        Icon(
                            Icons.Outlined.Delete,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.error
                        )
                    },
                    modifier = Modifier.combinedClickable(onClick = {
                        deleteConfirmArtwork = artwork
                        contextTargetArtwork = null
                    })
                )
            }
        }
    }

    deleteConfirmArtwork?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteConfirmArtwork = null },
            title = { Text("「${target.displayTitle}」を削除しますか？") },
            text = { Text("端末内のコピー画像とメタデータが削除されます（Google Drive 同期時は Drive のゴミ箱に移動します）。") },
            confirmButton = {
                TextButton(onClick = {
                    viewModel.deleteArtwork(target.id)
                    deleteConfirmArtwork = null
                }) {
                    Text("削除", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteConfirmArtwork = null }) {
                    Text("キャンセル")
                }
            }
        )
    }
}

@Composable
private fun SearchAndModeBar(
    searchText: String,
    searchMode: SearchMode,
    onSearchTextChange: (String) -> Unit,
    onSearchModeChange: (SearchMode) -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        OutlinedTextField(
            value = searchText,
            onValueChange = onSearchTextChange,
            placeholder = {
                Text(
                    if (searchMode == SearchMode.AI) {
                        "AI検索（例: 夜空、青い髪、猫、モノクロ）"
                    } else {
                        "タイトル・作者・元作品・タグで検索"
                    },
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            },
            leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null) },
            trailingIcon = {
                if (searchText.isNotEmpty()) {
                    IconButton(onClick = { onSearchTextChange("") }) {
                        Icon(Icons.Outlined.Close, contentDescription = "クリア")
                    }
                }
            },
            singleLine = true,
            shape = CircleShape,
            modifier = Modifier.fillMaxWidth()
        )

        SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
            SearchMode.entries.forEachIndexed { index, mode ->
                SegmentedButton(
                    selected = searchMode == mode,
                    onClick = { onSearchModeChange(mode) },
                    shape = SegmentedButtonDefaults.itemShape(index, SearchMode.entries.size)
                ) {
                    Text(mode.title)
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ArtworkGridCard(
    viewModel: FolioViewModel,
    result: ArtworkSearchResult,
    showMatchReason: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit
) {
    val artwork = result.artwork
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .combinedClickable(onClick = onClick, onLongClick = onLongClick),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Box {
            if (artwork.pageCount > 1) {
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .offset(x = 3.dp, y = (-3).dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.7f))
                )
            }

            val coverFile = artwork.coverPage?.let { viewModel.storage.fileFor(it) }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(4f / 5f)
                    .clip(RoundedCornerShape(12.dp))
                    .background(MaterialTheme.colorScheme.surfaceVariant)
                    .border(
                        width = 0.5.dp,
                        color = MaterialTheme.colorScheme.outlineVariant,
                        shape = RoundedCornerShape(12.dp)
                    )
            ) {
                if (coverFile != null && coverFile.exists()) {
                    AsyncImage(
                        model = coverFile,
                        contentDescription = artwork.displayTitle,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize()
                    )
                } else {
                    Icon(
                        imageVector = Icons.Outlined.Image,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.align(Alignment.Center)
                    )
                }

                if (artwork.isFavorite) {
                    Surface(
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.86f),
                        modifier = Modifier
                            .align(Alignment.TopStart)
                            .padding(6.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Star,
                            contentDescription = "お気に入り",
                            tint = Color(0xFFE5A913),
                            modifier = Modifier
                                .padding(4.dp)
                                .size(14.dp)
                        )
                    }
                }

                if (artwork.pageCount > 1) {
                    Surface(
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.86f),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(6.dp)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 7.dp, vertical = 3.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(3.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.FilterNone,
                                contentDescription = null,
                                modifier = Modifier.size(11.dp)
                            )
                            Text(
                                "${artwork.pageCount}",
                                style = MaterialTheme.typography.labelSmall
                            )
                        }
                    }
                }
            }
        }

        Column(modifier = Modifier.padding(horizontal = 2.dp)) {
            Text(
                text = artwork.displayTitle,
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            val subtitle = if (artwork.workKind == WorkKind.DERIVATIVE && artwork.sourceSeries.isNotEmpty()) {
                "${artwork.displayArtist} / ${artwork.sourceSeries}"
            } else {
                artwork.displayArtist
            }
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            if (showMatchReason && result.matchReasons.isNotEmpty()) {
                Text(
                    text = result.matchReasons.take(2).joinToString("・"),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

@Composable
private fun LibraryDrawerContent(
    viewModel: FolioViewModel,
    onSelectFilter: (SidebarFilter) -> Unit
) {
    var seriesExpanded by remember { mutableStateOf(true) }
    var charactersExpanded by remember { mutableStateOf(true) }
    var artistsExpanded by remember { mutableStateOf(true) }
    var tagsExpanded by remember { mutableStateOf(true) }

    ModalDrawerSheet(modifier = Modifier.width(300.dp)) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 12.dp, vertical = 16.dp)
        ) {
            Text(
                "Folio",
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
            )

            DrawerSectionHeader("ライブラリ")
            DrawerFilterItem("すべての作品", Icons.Outlined.GridView, viewModel.artworks.size, viewModel.selectedFilter == SidebarFilter.All) {
                onSelectFilter(SidebarFilter.All)
            }
            DrawerFilterItem("お気に入り", Icons.Outlined.StarBorder, viewModel.favoritesCount, viewModel.selectedFilter == SidebarFilter.Favorites) {
                onSelectFilter(SidebarFilter.Favorites)
            }
            DrawerFilterItem("複数ページ作品", Icons.Outlined.FilterNone, viewModel.multiPageCount, viewModel.selectedFilter == SidebarFilter.MultiPage) {
                onSelectFilter(SidebarFilter.MultiPage)
            }

            HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp))
            DrawerSectionHeader("区分")
            DrawerFilterItem("オリジナル", Icons.Outlined.Create, viewModel.originalCount, viewModel.selectedFilter == SidebarFilter.Original) {
                onSelectFilter(SidebarFilter.Original)
            }
            DrawerFilterItem("二次創作", Icons.Outlined.Book, viewModel.derivativeCount, viewModel.selectedFilter == SidebarFilter.Derivative) {
                onSelectFilter(SidebarFilter.Derivative)
            }

            if (viewModel.allSeries.isNotEmpty()) {
                ExpandableDrawerSection("元作品", seriesExpanded, { seriesExpanded = !seriesExpanded }) {
                    viewModel.allSeries.forEach { (name, count) ->
                        DrawerFilterItem(name, Icons.Outlined.Collections, count, viewModel.selectedFilter == SidebarFilter.Series(name)) {
                            onSelectFilter(SidebarFilter.Series(name))
                        }
                    }
                }
            }
            if (viewModel.allCharacters.isNotEmpty()) {
                ExpandableDrawerSection("キャラクター", charactersExpanded, { charactersExpanded = !charactersExpanded }) {
                    viewModel.allCharacters.forEach { (name, count) ->
                        DrawerFilterItem(name, Icons.Outlined.Person, count, viewModel.selectedFilter == SidebarFilter.Character(name)) {
                            onSelectFilter(SidebarFilter.Character(name))
                        }
                    }
                }
            }
            if (viewModel.allArtists.isNotEmpty()) {
                ExpandableDrawerSection("作者", artistsExpanded, { artistsExpanded = !artistsExpanded }) {
                    viewModel.allArtists.forEach { (name, count) ->
                        DrawerFilterItem(name, Icons.Outlined.Person, count, viewModel.selectedFilter == SidebarFilter.Artist(name)) {
                            onSelectFilter(SidebarFilter.Artist(name))
                        }
                    }
                }
            }
            if (viewModel.allTags.isNotEmpty()) {
                ExpandableDrawerSection("タグ", tagsExpanded, { tagsExpanded = !tagsExpanded }) {
                    viewModel.allTags.forEach { (name, count) ->
                        DrawerFilterItem(name, Icons.Outlined.Tag, count, viewModel.selectedFilter == SidebarFilter.Tag(name)) {
                            onSelectFilter(SidebarFilter.Tag(name))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DrawerSectionHeader(title: String) {
    Text(
        title,
        style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)
    )
}

@Composable
private fun ExpandableDrawerSection(
    title: String,
    expanded: Boolean,
    onToggle: () -> Unit,
    content: @Composable () -> Unit
) {
    HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp))
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            title,
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        IconButton(onClick = onToggle, modifier = Modifier.size(28.dp)) {
            Icon(
                if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                contentDescription = null,
                modifier = Modifier.size(18.dp)
            )
        }
    }
    if (expanded) content()
}

@Composable
private fun DrawerFilterItem(
    title: String,
    icon: ImageVector,
    count: Int,
    selected: Boolean,
    onClick: () -> Unit
) {
    NavigationDrawerItem(
        label = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        icon = { Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp)) },
        badge = {
            if (count > 0) {
                Text("$count", style = MaterialTheme.typography.labelSmall)
            }
        },
        selected = selected,
        onClick = onClick
    )
}

@Composable
private fun EmptyLibraryState(
    onAddPhotos: () -> Unit,
    onAddXLink: () -> Unit,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            Icons.Outlined.Collections,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(48.dp)
        )
        Spacer(Modifier.height(14.dp))
        Text("作品がありません", style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(6.dp))
        Text(
            "端末の画像や X のリンクからイラストを登録できます。複数枚の画像を 1 つの作品としてまとめることも可能です。",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(18.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            androidx.compose.material3.Button(onClick = onAddPhotos) {
                Text("画像を追加")
            }
            OutlinedButton(onClick = onAddXLink) {
                Text("Xのリンクから追加")
            }
        }
    }
}

@Composable
private fun EmptySearchState(
    searchMode: SearchMode,
    hasQuery: Boolean,
    onClear: () -> Unit,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            Icons.Outlined.Search,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(44.dp)
        )
        Spacer(Modifier.height(12.dp))
        Text("一致する作品がありません", style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(6.dp))
        Text(
            if (searchMode == SearchMode.AI) {
                "AI検索のキーワードを変えるか、文字検索に切り替えてお試しください。"
            } else {
                "検索条件やフィルタを変更してお試しください。"
            },
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (hasQuery) {
            Spacer(Modifier.height(14.dp))
            OutlinedButton(onClick = onClear) {
                Text("検索をクリア")
            }
        }
    }
}
